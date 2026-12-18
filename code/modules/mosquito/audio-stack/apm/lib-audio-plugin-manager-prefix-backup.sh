#!/usr/bin/env bash
# Sourced by lib-audio-plugin-manager-core.sh — filtered Wine prefix snapshots.

# ── Wine prefix snapshots ────────────────────────────────────────────────
# Filtered by default: the plugin payload APM recorded, presets, registry and
# vendor ProgramData; Wine's own files and unrelated apps stay out. Scope `full`
# archives the whole prefix. shortcut: no incremental/dedup — retention bounds
# the cost.

prefix_backup_dir() {
  printf '%s\n' "${APM_PREFIX_BACKUP_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/audio-plugin-manager/prefix-backups}"
}

prefix_backup_sidecar() { printf '%s.json\n' "${1%.tar.zst}"; }

prefix_backup_count() {
  local dir; dir="$(prefix_backup_dir)"
  [[ -d $dir ]] || { echo 0; return 0; }
  find "$dir" -maxdepth 1 -type f -name '*.tar.zst' 2>/dev/null | wc -l
}

prefix_backup_label_slug() {
  printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '-' | sed 's/-\{2,\}/-/g; s/^-//; s/-$//'
}

prefix_backup_zstd() {
  case "${BACKUP_COMPRESSION:-fastest}" in
    fast|fastest) printf '%s' "zstd -3 -T0" ;;
    *)            printf '%s' "zstd -10 --long=27 -T0" ;;
  esac
}

prefix_backup_plugin_roots() {
  printf '%s\n' \
    "drive_c/Program Files/Steinberg/VSTPlugins" \
    "drive_c/Program Files (x86)/Steinberg/VSTPlugins" \
    "drive_c/Program Files/Common Files/VST3" \
    "drive_c/Program Files/Common Files/CLAP" \
    "drive_c/Program Files/Common Files/VST2"
}

# rel path of a plugin file -> the vendor/bundle directory that owns it
prefix_backup_bundle_rel() {
  local rel="$1" root
  while IFS= read -r root; do
    if [[ $rel == "$root"/* ]]; then
      rel="${rel#"$root"/}"
      printf '%s/%s\n' "$root" "${rel%%/*}"
      return 0
    fi
  done < <(prefix_backup_plugin_roots)
  dirname -- "$rel"
}

# <prefix> -> relative Program Files directories holding standalone apps,
# tracked or not, one per line, plugin format roots excluded.
prefix_backup_standalone_apps() {
  local prefix="${1%/}" p rel root skip
  while IFS= read -r p; do
    [[ -n $p ]] || continue
    is_uninstaller "$(basename "$p")" && continue
    is_native_win_app "$(basename "$p")" && continue
    rel="${p#"$prefix"/}"
    skip=false
    while IFS= read -r root; do
      [[ $rel == "$root"/* ]] && { skip=true; break; }
    done < <(prefix_backup_plugin_roots)
    $skip && continue
    dirname -- "$rel"
  done < <(find "$prefix/drive_c/Program Files" "$prefix/drive_c/Program Files (x86)" \
             -type f -iname '*.exe' 2>/dev/null) | sort -u
}

# <prefix> -> JSON [{key,vendor,name,formats:[...]}] for every plugin inside the
# prefix plus the host-native plugins, formats merged per plugin.
prefix_backup_plugin_inventory() {
  local prefix="${1%/}" root p rel fmt
  {
    while IFS= read -r root; do
      [[ -d $prefix/$root ]] || continue
      case "$root" in
        *VST3) fmt=vst3 ;;
        *CLAP) fmt=clap ;;
        *)     fmt=vst2 ;;
      esac
      find "$prefix/$root" -maxdepth 2 \( -name '*.vst3' -o -name '*.clap' -o -name '*.dll' \) -print0 2>/dev/null |
        while IFS= read -r -d '' p; do
          is_runtime_dep_dll "$p" && continue
          rel="${p#"$prefix/$root/"}"
          printf '%s\t%s\n' "${rel%.*}" "$fmt"
        done
    done < <(prefix_backup_plugin_roots)
    while IFS=$'\t' read -r p fmt _loc _enabled; do
      [[ -n $p ]] || continue
      printf 'Native/%s\t%s\n' "$(native_plugin_label "$p")" "$fmt"
    done < <(scan_native_plugins 2>/dev/null || true)
  } | sort -u |
    awk -F'\t' '
      { f[$1] = f[$1] " " $2 }
      END {
        for (k in f) {
          n = split(k, a, "/"); name = a[n]; vendor = ""
          for (i = 1; i < n; i++) vendor = vendor (i > 1 ? "/" : "") a[i]
          printf "%s\t%s\t%s\t%s\n", vendor, name, k, f[k]
        }
      }' | sort -t$'\t' -k1,1 -k2,2 |
    jq -R -s 'split("\n") | map(select(length > 0) | split("\t")
      | {key: .[2], vendor: .[0], name: .[1],
         formats: (.[3] | split(" ") | map(select(length > 0)) | unique
           | sort_by(if . == "vst2" then 0 elif . == "vst3" then 1 elif . == "clap" then 2 else 3 end))})'
}

# <prefix> [scope] -> manifest JSON on stdout
prefix_backup_manifest() {
  local prefix="${1%/}" scope="${2:-plugins}"
  local prefix_bytes selected_bytes plugins standalone_apps standalone_json
  prefix_bytes="$(du -sb -- "$prefix" 2>/dev/null | cut -f1)"
  prefix_bytes="${prefix_bytes:-0}"
  plugins="$(prefix_backup_plugin_inventory "$prefix")"
  standalone_apps="$(prefix_backup_standalone_apps "$prefix")"
  standalone_json="$(printf '%s\n' "$standalone_apps" | jq -R -s 'split("\n") | map(select(length > 0))')"
  if [[ $scope == full ]]; then
    jq -nc --arg prefix "$prefix" --arg scope "$scope" --arg created "$(date -Iseconds)" \
      --argjson prefix_bytes "$prefix_bytes" --argjson plugins "$plugins" \
      --argjson standalone_apps "$standalone_json" \
      '{schema:2,kind:"prefix-backup",created:$created,prefix:$prefix,scope:$scope,
        entries:[{path:".",bytes:$prefix_bytes}],selected_bytes:$prefix_bytes,
        prefix_bytes:$prefix_bytes,excluded_bytes:0,plugins:$plugins,
        standalone_apps:$standalone_apps}'
    return 0
  fi

  local vendors rel p b listf
  vendors="$(jq -r '.plugins | keys[]' "$STATE_FILE" 2>/dev/null | cut -d/ -f1 | sort -u || true)"
  listf="$(mktemp)"
  {
    # every plugin format root (covers tracked and hand-copied plugins)
    prefix_backup_plugin_roots
    # tracked files/standalones living outside those roots
    if [[ -f $STATE_FILE ]]; then
      while IFS= read -r p; do
        [[ $p == "$prefix"/* ]] || continue
        prefix_backup_bundle_rel "${p#"$prefix"/}"
      done < <(jq -r '.plugins[] | (.files[]?, .standalones[]?)' "$STATE_FILE" 2>/dev/null || true)
    fi
    # every standalone app executable in Program Files (tracked or not)
    [[ -n $standalone_apps ]] && printf '%s\n' "$standalone_apps"
    # presets / plugin state (globs must resolve against the prefix)
    for b in "$prefix"/drive_c/users/*; do
      [[ -d $b ]] || continue
      for rel in AppData/Roaming AppData/Local Documents; do
        [[ -d $b/$rel ]] && printf 'drive_c/users/%s/%s\n' "$(basename "$b")" "$rel"
      done
    done
    # registry
    printf '%s\n' system.reg user.reg userdef.reg
    # vendor data (licences included: iLok / PACE)
    for rel in "drive_c/ProgramData/iLok" "drive_c/ProgramData/PACE Anti-Piracy"; do
      printf '%s\n' "$rel"
    done
    for b in "$prefix"/drive_c/ProgramData/*; do
      [[ -d $b ]] || continue
      b="$(basename "$b")"
      while IFS= read -r rel; do
        [[ -n $rel ]] || continue
        if [[ ${b,,} == *"${rel,,}"* || ${rel,,} == *"${b,,}"* ]]; then
          printf 'drive_c/ProgramData/%s\n' "$b"
          break
        fi
      done <<< "$vendors"
    done
  } | awk '
    { if (seen[$0]++) next; cand[++n] = $0 }
    END {
      for (i = 1; i <= n; i++) {
        skip = 0
        for (j = 1; j < i; j++) if (index(cand[i], cand[j] "/") == 1) { skip = 1; break }
        if (!skip) print cand[i]
      }
    }' > "$listf"
  local -a rels=()
  while IFS= read -r rel; do
    rel="${rel%/}"
    [[ -n $rel && -e "$prefix/$rel" ]] && rels+=("$rel")
  done < "$listf"
  rm -f "$listf"

  local -a rows=()
  for rel in "${rels[@]}"; do
    b="$(du -sb -- "$prefix/$rel" 2>/dev/null | cut -f1)"
    rows+=("$(printf '%s\t%s' "$rel" "${b:-0}")")
  done
  selected_bytes=0
  if ((${#rows[@]})); then
    selected_bytes="$(printf '%s\n' "${rows[@]}" | cut -f2 | awk '{s+=$1} END {print s+0}')"
  fi
  printf '%s\n' "${rows[@]:-}" | jq -R -s \
    --arg prefix "$prefix" --arg scope "$scope" --arg created "$(date -Iseconds)" \
    --argjson prefix_bytes "$prefix_bytes" --argjson selected "$selected_bytes" \
    --argjson plugins "$plugins" --argjson standalone_apps "$standalone_json" '
    split("\n") | map(select(length > 0)) | map(split("\t") | {path:.[0], bytes:(.[1]|tonumber)}) as $e |
    {schema:2, kind:"prefix-backup", created:$created, prefix:$prefix, scope:$scope,
     entries:$e, selected_bytes:$selected, prefix_bytes:$prefix_bytes,
     excluded_bytes: (($prefix_bytes - $selected) | if . < 0 then 0 else . end),
     plugins:$plugins, standalone_apps:$standalone_apps}'
}

prefix_backup_human() { # bytes -> "1.2 GB", same units as the TUI recap
  awk -v b="${1:-0}" 'BEGIN { split("B KB MB GB TB", u, " "); i=1
    while (b >= 1024 && i < 5) { b /= 1024; i++ }
    printf (i == 1 ? "%d %s\n" : "%.1f %s\n"), b, u[i] }'
}

prefix_backup_scope_label() {
  case "${1:-plugins}" in
    full) printf 'the whole prefix' ;;
    *) printf 'the plugins and user data' ;;
  esac
}

prefix_backup_log_text() { # <manifest json> [note] [archive bytes]
  local manifest="$1" note="${2:-}" archive_bytes="${3:-}" created name scope when
  local win_rows native_rows standalone_rows rows key label disp
  IFS=$'\t' read -r created name scope < <(
    jq -r '[.created, (.prefix | split("/") | last | ltrimstr(".")), .scope] | @tsv' <<<"$manifest")
  when="$(date -d "$created" '+%Y-%m-%d %H:%M' 2>/dev/null || printf '%s' "$created")"
  printf '# Wine prefix snapshot — %s\n\n' "$name"
  printf -- '- Created: %s\n' "$when"
  printf -- '- Scope: %s\n' "$(prefix_backup_scope_label "$scope")"
  printf -- '- Entries: %s\n' "$(jq -r '.plugins | length' <<<"$manifest")"
  if [[ $archive_bytes =~ ^[0-9]+$ ]]; then
    printf -- '- Compressed: %s\n' "$(prefix_backup_human "$archive_bytes")"
  fi

  # One row per Windows plugin, formats merged, vendor groups directly under
  # the header (no "Plugins" heading). Plugins with no vendor come last, and
  # vendor groups sit directly under one another with no blank line between.
  if jq -e '.plugins | type == "array"' <<<"$manifest" >/dev/null 2>&1; then
    win_rows="$(jq -r '
      .plugins
      | map(select(((.vendor // "") != "Native") and (((.key // "") | startswith("Native/")) | not)))
      | sort_by(.name)
      | group_by(.vendor // "")
      | sort_by((.[0].vendor // "") == "", (.[0].vendor // ""))[]
      | (if (.[0].vendor // "") != "" then "### \(.[0].vendor)" else empty end),
        (.[] | "- \(.name) [\([.formats[] |
          if . == "vst3" then "v3" elif . == "vst2" then "v2" else . end] | join(" "))]")' <<<"$manifest")"
    if [[ -n $win_rows ]]; then
      printf '\n%s\n' "$win_rows"
    fi
    native_rows="$(jq -r '
      .plugins
      | map(select(((.vendor // "") == "Native") or ((.key // "") | startswith("Native/"))))
      | sort_by(.name)
      | .[] | "- \(.name) [\([.formats[] |
          if . == "vst3" then "v3" elif . == "vst2" then "v2" else . end] | join(" "))]"' <<<"$manifest")"
    if [[ -n $native_rows ]]; then
      printf '\n## Native plugins\n%s\n' "$native_rows"
    fi
  fi

  if [[ $scope == full ]]; then
    # The full snapshot keeps the whole prefix: show the same standalone apps
    # section as a filtered snapshot, then one short sentence for the rest.
    standalone_rows="$(jq -r '
      def short:
        if startswith("drive_c/Program Files (x86)/") then sub("^drive_c/Program Files \\(x86\\)/"; "(x86)/")
        elif startswith("drive_c/Program Files/") then sub("^drive_c/Program Files/"; "")
        elif startswith("drive_c/") then sub("^drive_c/"; "")
        else . end;
      ((.standalone_apps // []) | map(short) | unique | sort)[]
      | "- \(.)"' <<<"$manifest")"
    if [[ -n $standalone_rows ]]; then
      printf '\n## Standalone apps\n%s\n' "$standalone_rows"
    fi
    printf '\nAll presets and user data, licences and registry present in this prefix are kept in this snapshot, along with every other entry it contains.\n'
  else
    rows="$(jq -r '
      def in_plugin_root:
        startswith("drive_c/Program Files/Steinberg/VSTPlugins")
        or startswith("drive_c/Program Files (x86)/Steinberg/VSTPlugins")
        or startswith("drive_c/Program Files/Common Files/VST3")
        or startswith("drive_c/Program Files/Common Files/CLAP")
        or startswith("drive_c/Program Files/Common Files/VST2");
      def group:
        if in_plugin_root then empty
        elif startswith("drive_c/Program Files/")
          or startswith("drive_c/Program Files (x86)/") then ["1", "Standalone apps"]
        elif startswith("drive_c/ProgramData/iLok")
          or startswith("drive_c/ProgramData/PACE Anti-Piracy") then ["3", "Licences"]
        elif startswith("drive_c/ProgramData/")
          or startswith("drive_c/users/") then ["2", "Presets and user data"]
        elif test("\\.reg$") then ["4", "Registry"]
        else ["5", "Other files in the prefix"] end;
      def short:
        if startswith("drive_c/Program Files (x86)/") then sub("^drive_c/Program Files \\(x86\\)/"; "(x86)/")
        elif startswith("drive_c/Program Files/") then sub("^drive_c/Program Files/"; "")
        elif startswith("drive_c/ProgramData/") then sub("^drive_c/ProgramData/"; "")
        elif startswith("drive_c/users/") then sub("^drive_c/users/"; "")
        elif startswith("drive_c/") then sub("^drive_c/"; "")
        else . end;
      (.entries // [])[] | (.path | group) as $g
        | [$g[0], $g[1], (.path | short)] | @tsv' <<<"$manifest")"
    while IFS= read -r key; do
      [[ -n $key ]] || continue
      label="$(printf '%s\n' "$rows" | awk -F'\t' -v k="$key" '$1 == k { print $2; exit }')"
      printf '\n## %s\n' "$label"
      while IFS=$'\t' read -r _ _ disp; do
        [[ -n $disp ]] || continue
        printf -- '- %s\n' "$disp"
      done < <(printf '%s\n' "$rows" | awk -F'\t' -v k="$key" '$1 == k' | sort -t$'\t' -k3,3)
    done < <(printf '%s\n' "$rows" | awk -F'\t' 'NF && !seen[$1]++ { print $1 }' | sort)
  fi
  if [[ -n $note ]]; then
    printf '\n_%s_\n' "$note"
  fi
  return 0
}

prefix_backup_prune() { # <archive just written>
  local keep_path="${1:-}" keep="${BACKUP_KEEP:-3}" cap_gb="${BACKUP_CAP_GB:-20}"
  local dir a i=0 used cap_kb keep_prefix="" sidecar ap
  dir="$(prefix_backup_dir)"
  [[ -d $dir ]] || return 0
  if [[ -n $keep_path ]]; then
    sidecar="$(prefix_backup_sidecar "$keep_path")"
    keep_prefix="$(jq -r '.prefix // ""' "$sidecar" 2>/dev/null || true)"
    keep_prefix="${keep_prefix%/}"
  fi
  cap_kb=$((cap_gb * 1024 * 1024))
  local -a all=()
  mapfile -t all < <(find "$dir" -maxdepth 1 -type f -name '*.tar.zst' 2>/dev/null | sort -r)
  for a in "${all[@]:-}"; do
    [[ -n $a ]] || continue
    if [[ -n $keep_prefix ]]; then
      ap="$(jq -r '.prefix // ""' "$(prefix_backup_sidecar "$a")" 2>/dev/null || true)"
      [[ "${ap%/}" == "$keep_prefix" ]] || continue
    fi
    i=$((i + 1))
    ((i > keep)) || continue
    [[ $a == "$keep_path" ]] && continue
    prefix_backup_delete "$a" >/dev/null 2>&1 &&
      msg "retention: removed old snapshot $(basename "$a")" >&2
  done
  while :; do
    used="$(du -sk "$dir" 2>/dev/null | cut -f1)"
    [[ -n $used ]] || break
    ((used > cap_kb)) || break
    a="$(find "$dir" -maxdepth 1 -type f -name '*.tar.zst' 2>/dev/null | sort | head -1)"
    [[ -n $a ]] || break
    [[ $a == "$keep_path" ]] && break
    prefix_backup_delete "$a" >/dev/null 2>&1 || break
    msg "retention: folder over ${cap_gb} GB, removed $(basename "$a")" >&2
  done
}

prefix_backup_estimate() { # <prefix> [scope]
  prefix_backup_manifest "${1%/}" "${2:-plugins}" |
    jq '{entries:((.plugins // []) | length), selected_bytes, prefix_bytes, excluded_bytes, scope}'
}

prefix_backup_label_taken() { # <prefix> <label>
  local prefix="${1%/}" label="${2:-}" dir sidecar p l
  label="${label#"${label%%[![:space:]]*}"}"
  label="${label%"${label##*[![:space:]]}"}"
  [[ -n $label ]] || return 1
  dir="$(prefix_backup_dir)"
  [[ -d $dir ]] || return 1
  while IFS= read -r sidecar; do
    p="$(jq -r '.prefix // ""' "$sidecar" 2>/dev/null || true)"
    [[ "${p%/}" == "$prefix" ]] || continue
    l="$(jq -r '.label // ""' "$sidecar" 2>/dev/null || true)"
    [[ $l == "$label" ]] && return 0
  done < <(find "$dir" -maxdepth 1 -type f -name '*.json' 2>/dev/null | sort)
  return 1
}

prefix_backup_create() { # <prefix> [label] [scope] -> prints the archive path
  local prefix="${1%/}" label="${2:-}" scope="${3:-${BACKUP_SCOPE:-plugins}}"
  [[ -d $prefix ]] || { warn "prefix not found: $prefix"; return 1; }
  if prefix_backup_label_taken "$prefix" "$label"; then
    warn "a snapshot named '$label' already exists for $(basename "$prefix") — choose another name"
    return 1
  fi
  command -v tar >/dev/null 2>&1 || { warn "tar not found"; return 1; }
  command -v zstd >/dev/null 2>&1 || { warn "zstd not found (needed for tar -I zstd)"; return 1; }
  apm_prefix_blocked "$prefix" && {
    warn "$(basename "$prefix") is in use by a DAW or a yabridge host — close it first"
    return 1
  }
  local manifest selected prefix_bytes free_kb warn_bytes
  manifest="$(prefix_backup_manifest "$prefix" "$scope")" || {
    warn "cannot build the snapshot manifest for $prefix"
    return 1
  }
  selected="$(jq -r '.selected_bytes' <<<"$manifest")"
  prefix_bytes="$(jq -r '.prefix_bytes' <<<"$manifest")"
  warn_bytes=$(( ${BACKUP_WARN_GB:-8} * 1000000000 ))
  if ((selected > warn_bytes)) && [[ ${APM_BACKUP_FORCE:-0} != 1 ]]; then
    warn "snapshot payload is $(prefix_backup_human "$selected") (warning threshold $(prefix_backup_human "$warn_bytes"))"
    warn "confirm it in the Audio Plugin Manager, or set APM_BACKUP_FORCE=1 to bypass this guard"
    return 3
  fi
  local dir
  dir="$(prefix_backup_dir)"
  mkdir -p "$dir" || return 1
  chmod 700 "$dir" 2>/dev/null || true
  free_kb="$(df -Pk "$dir" | awk 'NR==2 {print $4}')"
  if [[ -n $free_kb ]] && ((free_kb * 1024 < selected)); then
    warn "not enough space in $dir: need ~$(prefix_backup_human "$selected"), have $(prefix_backup_human $((free_kb * 1024)))"
    return 1
  fi

  local slug archive tmp stage list pname
  slug="$(prefix_backup_label_slug "$label")"
  pname="$(basename "$prefix")"
  pname="${pname#.}"
  archive="$dir/${pname:-prefix}-$(date +%Y%m%d-%H%M%S)${slug:+-$slug}.tar.zst"
  tmp="$archive.part"
  stage="$(mktemp -d)" || return 1
  list="$stage/paths"
  printf '%s\n' "$manifest" > "$stage/manifest.json"
  jq -r '.entries[].path' <<<"$manifest" > "$list" 2>/dev/null || true
  prefix_backup_log_text "$manifest" "compression: ${BACKUP_COMPRESSION:-fastest}" > "$stage/snapshot.log"

  msg "Snapshotting $(basename "$prefix") — $(prefix_backup_human "$selected") selected, $(jq -r '.plugins | length' <<<"$manifest") plugins, ${BACKUP_COMPRESSION:-fastest}…" >&2
  local ok_tar=1
  if [[ $scope == full ]]; then
    tar -I "$(prefix_backup_zstd)" -cf "$tmp" -C "$(dirname "$prefix")" "$(basename "$prefix")" || ok_tar=0
  else
    tar -I "$(prefix_backup_zstd)" -cf "$tmp" -C "$stage" manifest.json snapshot.log \
      -C "$prefix" --verbatim-files-from --files-from "$list" || ok_tar=0
  fi
  rm -rf "$stage"
  if ((!ok_tar)); then
    rm -f "$tmp"
    warn "snapshot failed for $prefix — nothing was kept"
    return 1
  fi
  chmod 600 "$tmp"
  mv -f "$tmp" "$archive" || return 1
  jq -c --arg archive "$archive" --arg label "$label" \
    --argjson bytes "$(stat -c %s "$archive" 2>/dev/null || echo 0)" \
    '. + {archive:$archive, label:$label, bytes:$bytes}' <<<"$manifest" > "$(prefix_backup_sidecar "$archive")"
  chmod 600 "$(prefix_backup_sidecar "$archive")"
  prefix_backup_prune "$archive"
  ok "prefix snapshot created: $archive ($(prefix_backup_human "$(stat -c %s "$archive" 2>/dev/null || echo 0)"), from $(prefix_backup_human "$prefix_bytes"))" >&2
  printf '%s\n' "$archive"
}

prefix_backup_uninstall_plugin_name() { # <pick> -> plugin name used in the label
  local pick="$1" kind="${1%%:*}" target="${1#*:}" name
  if [[ $kind == win ]]; then
    name="$(basename "$target")"
  else
    name="$(basename "${target%.hidden}")"
    name="${name%.*}"
  fi
  printf '%s\n' "${name:-plugin}"
}

# One batch uninstalls several targets back to back: the first target snapshots
# the prefix, later targets in the same batch reuse it.
prefix_backup_uninstall_seen() { # <prefix> -> 0 when this batch already snapshotted it
  local prefix="${1%/}"
  [[ -n ${APM_BEFORE_UNINSTALL_SEEN:-} && $APM_BEFORE_UNINSTALL_SEEN == *"|$prefix|"* ]]
}

prefix_backup_before_uninstall() { # <prefix> <plugin name>
  local prefix="${1%/}" plugin="${2:-plugin}" label base n=2 archive
  prefix_backup_uninstall_seen "$prefix" && return 0
  label="before-uninstall-$plugin"
  base="$label"
  while prefix_backup_label_taken "$prefix" "$label"; do
    label="$base-$n"
    n=$((n + 1))
  done
  msg "Snapshotting $(basename "$prefix") before uninstalling $plugin…" >&2
  if archive="$(APM_BACKUP_FORCE=1 prefix_backup_create "$prefix" "$label")"; then
    msg "snapshot kept: $(basename "$archive")" >&2
    APM_BEFORE_UNINSTALL_SEEN="${APM_BEFORE_UNINSTALL_SEEN:-}|$prefix|"
    export APM_BEFORE_UNINSTALL_SEEN
  else
    warn "could not snapshot the prefix before uninstalling $plugin — continuing" >&2
  fi
}

prefix_backup_entries() { # JSON per backup, newest first
  local dir archive sidecar
  dir="$(prefix_backup_dir)"
  [[ -d $dir ]] || return 0
  while IFS= read -r archive; do
    sidecar="$(prefix_backup_sidecar "$archive")"
    if [[ -f $sidecar ]] && jq -e . "$sidecar" >/dev/null 2>&1; then
      jq -c --arg archive "$archive" \
        '{archive:$archive, prefix:(.prefix // ""), label:(.label // ""),
          date:(.date // .created // ""), scope:(.scope // "full"),
          bytes:(.bytes // 0), entries:((.plugins // .entries // []) | length)}' "$sidecar"
      continue
    fi
    jq -nc --arg archive "$archive" --arg date "$(date -Iseconds -r "$archive" 2>/dev/null || true)" \
      --argjson bytes "$(stat -c %s "$archive" 2>/dev/null || echo 0)" \
      '{archive:$archive, prefix:"", label:"", date:$date, scope:"full", bytes:$bytes, entries:0}'
  done < <(find "$dir" -maxdepth 1 -type f -name '*.tar.zst' 2>/dev/null | sort -r)
}

prefix_backup_safe_rel() { # rel path -> 0 when it cannot escape the prefix
  local rel="$1"
  [[ -n $rel && $rel != /* ]] || return 1
  case "/$rel/" in */../*) return 1 ;; esac
  return 0
}

prefix_backup_restore() { # <archive>
  local archive dir sidecar prefix manifest
  dir="$(prefix_backup_dir)"
  archive="$(realpath -m "$1")"
  [[ $archive == "$dir"/* ]] || { warn "not an audio-plugin-manager prefix snapshot: $archive"; return 1; }
  [[ -f $archive ]] || { warn "snapshot not found: $archive"; return 1; }
  sidecar="$(prefix_backup_sidecar "$archive")"
  prefix="$(jq -r '.prefix // empty' "$sidecar" 2>/dev/null || true)"
  [[ -n $prefix ]] || { warn "snapshot has no prefix record: $sidecar"; return 1; }
  prefix="${prefix%/}"
  [[ -d $prefix/drive_c ]] || { warn "prefix no longer exists: $prefix"; return 1; }
  apm_prefix_blocked "$prefix" && {
    warn "$(basename "$prefix") is in use by a DAW or a yabridge host — close it first"
    return 1
  }
  manifest="$(tar --zstd -xOf "$archive" manifest.json 2>/dev/null || true)"
  local scope="full"
  [[ -n $manifest ]] && scope="$(jq -r '.scope // "full"' <<<"$manifest" 2>/dev/null || echo full)"
  local -a members=()
  mapfile -t members < <(tar --zstd -tf "$archive" 2>/dev/null || true)
  ((${#members[@]})) || { warn "cannot read $archive"; return 1; }
  local member
  for member in "${members[@]}"; do
    case $member in manifest.json|snapshot.log) continue ;; esac
    prefix_backup_safe_rel "$member" || { warn "refusing to restore: unsafe member '$member'"; return 1; }
  done
  if [[ $scope != plugins || -z $manifest ]]; then
    prefix_backup_restore_full "$archive" "$prefix"
    return $?
  fi
  local -a entries=()
  mapfile -t entries < <(jq -r '.entries[].path' <<<"$manifest" | while IFS= read -r member; do
    [[ $member == "." ]] && continue
    printf '%s\n' "$member"
  done)
  for member in "${entries[@]}"; do
    prefix_backup_safe_rel "$member" || { warn "refusing to restore: unsafe entry '$member'"; return 1; }
  done
  local extract ts rel
  extract="$(mktemp -d "$(dirname "$prefix")/.apm-restore.XXXXXX")" || return 1
  if ! tar --zstd -xf "$archive" -C "$extract" --exclude=manifest.json --exclude=snapshot.log 2>/dev/null; then
    rm -rf "$extract"
    warn "extraction failed — the current prefix was not touched"
    return 1
  fi
  ts="$(date +%Y%m%d-%H%M%S)"
  for rel in "${entries[@]}"; do
    [[ -e "$prefix/$rel" ]] || continue
    mkdir -p "$(dirname "$prefix/$rel")"
    mv "$prefix/$rel" "$prefix/$rel.before-restore-$ts" || {
      rm -rf "$extract"
      warn "cannot move $rel aside — restore stopped, nothing else was touched"
      return 1
    }
  done
  for rel in "${entries[@]}"; do
    [[ -e "$extract/$rel" ]] || continue
    mkdir -p "$(dirname "$prefix/$rel")"
    mv "$extract/$rel" "$prefix/$rel" || {
      rm -rf "$extract"
      warn "restore stopped at $rel — earlier entries are in place, older ones kept as .before-restore-$ts"
      return 1
    }
  done
  rm -rf "$extract"
  ok "prefix restored. Previous entries kept as *.before-restore-$ts"
}

prefix_backup_restore_full() { # <archive> <prefix>
  local archive="$1" prefix="${2%/}" base extract tmp
  base="$(basename "$prefix")"
  extract="$(mktemp -d "$(dirname "$prefix")/.apm-restore.XXXXXX")" || return 1
  if ! tar --zstd -xf "$archive" -C "$extract"; then
    rm -rf "$extract"
    warn "extraction failed — the current prefix was not touched"
    return 1
  fi
  [[ -d $extract/$base ]] || { rm -rf "$extract"; warn "archive does not hold $base"; return 1; }
  tmp="$prefix.before-restore-$(date +%Y%m%d-%H%M%S)"
  mv "$prefix" "$tmp" || { rm -rf "$extract"; warn "cannot move the current prefix aside"; return 1; }
  if ! mv "$extract/$base" "$prefix"; then
    mv "$tmp" "$prefix"
    rm -rf "$extract"
    warn "restore failed — the current prefix is back in place"
    return 1
  fi
  rm -rf "$extract"
  ok "prefix restored. Previous state kept at: $tmp"
}

prefix_backup_delete() { # <archive> permanent; retention prune only
  local archive dir
  dir="$(prefix_backup_dir)"
  archive="$(realpath -m "$1")"
  [[ $archive == "$dir"/* && -f $archive ]] || { warn "not an audio-plugin-manager prefix snapshot: $archive"; return 1; }
  rm -f "$archive" "$(prefix_backup_sidecar "$archive")"
  ok "backup deleted: $archive"
}

# The TUI's delete key parks a snapshot in the quarantine instead of destroying
# it: archive and sidecar move together, nothing is removed until the user
# empties the quarantine.
prefix_backup_quarantine() { # <archive>
  local archive dir side qbase qdir
  dir="$(prefix_backup_dir)"
  archive="$(realpath -m "$1")"
  [[ $archive == "$dir"/* && -f $archive ]] || { warn "not an audio-plugin-manager prefix snapshot: $archive"; return 1; }
  qbase="$(apm_quarantine_root)"
  mkdir -p "$qbase" || return 1
  qdir="$(mktemp -d "$qbase/$(date +%Y%m%d-%H%M%S)-prefix-snapshot.XXXXXX")" || return 1
  side="$(prefix_backup_sidecar "$archive")"
  if ! mv "$archive" "$qdir/"; then
    rmdir "$qdir" 2>/dev/null
    warn "could not quarantine $archive"
    return 1
  fi
  [[ -f $side ]] && mv "$side" "$qdir/" || true
  ok "snapshot moved to quarantine: $archive -> $qdir (nothing is destroyed; empty the quarantine to reclaim the space)"
}

prefix_backup_log() { # <archive>
  local archive dir manifest sidecar
  dir="$(prefix_backup_dir)"
  archive="$(realpath -m "$1")"
  [[ $archive == "$dir"/* && -f $archive ]] || { warn "not an audio-plugin-manager prefix snapshot: $archive"; return 1; }
  # The sidecar holds the same manifest: no need to open the archive.
  sidecar="$(prefix_backup_sidecar "$archive")"
  local bytes; bytes="$(stat -c %s "$archive" 2>/dev/null || echo 0)"
  if [[ -f $sidecar ]] && jq -e '.entries | type == "array"' "$sidecar" >/dev/null 2>&1; then
    prefix_backup_log_text "$(cat "$sidecar")" "" "$bytes"
    return 0
  fi
  if manifest="$(tar --zstd -xOf "$archive" manifest.json 2>/dev/null)" && [[ -n $manifest ]]; then
    prefix_backup_log_text "$manifest" "" "$bytes"
    return 0
  fi
  tar --zstd -xOf "$archive" snapshot.log 2>/dev/null && return 0
  echo "This snapshot has no log (taken before snapshots embedded one)."
  printf 'Archive: %s\nSize: %s\n' "$archive" "$(prefix_backup_human "$(stat -c %s "$archive" 2>/dev/null || echo 0)")"
}

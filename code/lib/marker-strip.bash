#!/usr/bin/env bash

marker_strip() {
  local file="${1:-}" start="${2:-}" end="${3:-}" boundary="${4:-}" tmp rc
  [[ -n $file && -n $start && -n $end ]] || {
    printf 'marker_strip: file, start and end markers are all required\n' >&2
    return 2
  }
  [[ -f $file ]] || return 0
  grep -qF -- "$start" "$file" || return 0   # not installed yet

  tmp="$(mktemp "${file}.marker-strip.XXXXXX")" || return 1
  awk -v s="$start" -v e="$end" -v b="$boundary" '
    function flush_pending(   i) { for (i = 1; i <= pn; i++) print pend[i]; pn = 0; pending = 0 }
    {
      if (!pending && !inside && index($0, s)) {
        pending = 1; pn = 1; pend[pn] = $0; next
      }
      if (pending) {
        if (index($0, e)) { pn = 0; pending = 0; next }
        if (index($0, s)) { pn = 1; pend[pn] = $0; next }
        marker_line = (b == "") ? ($0 ~ />>>|<<</) : (index($0, b) == 1)
        if (marker_line) { pn = 0; pending = 0; cut = 1; print; next }
        pend[++pn] = $0; next
      }
      print
    }
    END {
      if (pending) { flush_pending(); exit 3 }
      if (cut) exit 4
    }
  ' "$file" > "$tmp"
  rc=$?
  if (( rc == 0 || rc == 4 )); then
    chmod --reference="$file" "$tmp" 2>/dev/null || true
    mv -f "$tmp" "$file"
    if (( rc == 4 )); then
      printf 'marker_strip: %s had an unterminated block; cut it back to the next block boundary\n' "$file" >&2
    fi
    return 0
  fi
  rm -f "$tmp"
  printf 'marker_strip: %s has an unterminated block and no following boundary — left untouched\n' "$file" >&2
  return 1
}

#!/usr/bin/env bash

marker_strip() {
  local file="${1:-}" start="${2:-}" end="${3:-}" boundary="${4:--- }"
  [[ -n $file && -n $start && -n $end ]] || {
    printf 'marker_strip: file, start and end markers are all required\n' >&2
    return 2
  }
  [[ -f $file ]] || return 0

  if ! grep -qF -- "$start" "$file"; then
    return 0   # not installed yet — appending is the right thing to do
  fi

  if grep -qF -- "$end" "$file"; then
    awk -v s="$start" -v e="$end" '
      !done && index($0, s)  { inside = 1; next }
      !done && inside && index($0, e) { inside = 0; done = 1; next }
      !done && inside        { next }
      { print }
    ' "$file" > "$file.marker-strip.tmp" && mv "$file.marker-strip.tmp" "$file"
    return 0
  fi

  local tmp
  tmp=$(mktemp)
  if awk -v s="$start" -v b="$boundary" '
        !done && index($0, s) { inside = 1; hit = 0; next }
        !done && inside {
          if (index($0, b) == 1) { inside = 0; done = 1; print; next }
          hit = 1; next
        }
        { print }
        END { if (!done && hit) exit 3 }
      ' "$file" > "$tmp"; then
    mv "$tmp" "$file"
    printf 'marker_strip: %s had an unterminated block; cut it back to the next block boundary\n' "$file" >&2
    return 0
  fi
  rm -f "$tmp"
  printf 'marker_strip: %s has an unterminated block and no following boundary — left untouched\n' "$file" >&2
  return 1
}

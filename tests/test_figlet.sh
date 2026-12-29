#!/usr/bin/env bash
# Unit tests for pure-Bash Figlet banner renderer (lib/figlet.sh)

# shellcheck source=lib/figlet.sh
source "$ROOT_DIR/lib/figlet.sh"

out="$(figlet_render "TMD" 80)"
line_count="$(printf '%s\n' "$out" | wc -l)"
assert_eq "5" "$line_count" "figlet_render emits exactly 5 rows"

# Verify width bounding
narrow="$(figlet_render "TERMINAL MEDIA DASHBOARD" 18)"
max_w=0
while IFS= read -r l; do
    (( ${#l} > max_w )) && max_w=${#l}
done <<< "$narrow"
assert_ok "figlet_render respects max_width=18 (actual=$max_w)" test "$max_w" -le 18

# Verify lowercase & digits render non-empty glyphs
digits="$(figlet_render "a1!" 40)"
first_row="$(printf '%s\n' "$digits" | head -n 1)"
assert_ok "figlet_render handles lowercase and digits" test -n "$first_row"

#!/usr/bin/env bash
# Unit tests for lib/terminal.sh layout math and UTF-8 safe padding

# shellcheck source=lib/config.sh
source "$ROOT_DIR/lib/config.sh"
# shellcheck source=lib/terminal.sh
source "$ROOT_DIR/lib/terminal.sh"

export LC_ALL="${LC_ALL:-C.UTF-8}"

# 1. str_fit must pad by characters, not bytes (regression: "[← ] Local Files │  │")
fitted="$(str_fit "[← ] Local Files" 20)"
assert_eq "20" "${#fitted}" "str_fit pads multi-byte '←' label to exactly 20 chars"
fitted2="$(str_fit "▶[YT ] Café ñ" 18)"
assert_eq "18" "${#fitted2}" "str_fit pads '▶' + accented title to exactly 18 chars"

# 2. Quality presets cap the video area and center it on huge terminals
TERM_COLS=220; TERM_ROWS=60; TMD_SHOW_SIDEBAR=1; TMD_SIDEBAR_SIZE=1
TMD_QUALITY=1; term_compute_layout
assert_eq "72" "$LAYOUT_VIDEO_W" "NORMAL quality caps video width at 72 cells"
assert_eq "22" "$LAYOUT_VIDEO_H" "NORMAL quality caps video height at 22 cells"
assert_ok "video area is centered inside canvas" test "$LAYOUT_VIDEO_COL" -gt "$LAYOUT_CANVAS_COL"

TMD_QUALITY=0; term_compute_layout
assert_eq "56" "$LAYOUT_VIDEO_W" "LITE quality caps video width at 56 cells"

TMD_QUALITY=2; term_compute_layout
assert_eq "$LAYOUT_CANVAS_W" "$LAYOUT_VIDEO_W" "HIGH quality uses the full canvas width"

# 3. Sidebar scales with the terminal so long titles fit, but leaves >= 40 cols for video
TMD_SIDEBAR_SIZE=1; term_compute_layout
assert_eq "88" "$LAYOUT_SIDEBAR_W" "medium sidebar = 40% of 220 cols"
TMD_SIDEBAR_SIZE=0; term_compute_layout
assert_eq "30" "$LAYOUT_SIDEBAR_W" "narrow sidebar = 30 cols"
TERM_COLS=80; TMD_SIDEBAR_SIZE=2; term_compute_layout
assert_ok "viewport keeps >= 40 cols on 80-col terminal (got $LAYOUT_VP_W)" test "$LAYOUT_VP_W" -ge 40
TMD_SIDEBAR_SIZE=1; TMD_QUALITY=1

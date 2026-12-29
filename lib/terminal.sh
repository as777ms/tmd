#!/usr/bin/env bash
# Terminal state management, layout geometry, and ANSI drawing primitives.

[[ -n "${_TMD_TERMINAL_LOADED:-}" ]] && return 0
readonly _TMD_TERMINAL_LOADED=1

TMD_ORIG_STTY=""
TMD_TERM_ACTIVE=0
TERM_COLS=80
TERM_ROWS=24

# Layout geometry computed by term_compute_layout
LAYOUT_SIDEBAR_W=0
LAYOUT_VP_COL=1
LAYOUT_VP_ROW=2
LAYOUT_VP_W=80
LAYOUT_VP_H=20
LAYOUT_CANVAS_COL=2
LAYOUT_CANVAS_ROW=3
LAYOUT_CANVAS_W=78
LAYOUT_CANVAS_H=18
LAYOUT_HUD_ROW=22

term_init() {
    if [[ -t 0 ]]; then
        TMD_ORIG_STTY="$(stty -g 2>/dev/null || true)"
        # Disable canonical echo so single-keypress & escape sequences don't echo
        stty -echo -icanon min 0 time 0 2>/dev/null || true
    fi
    TMD_TERM_ACTIVE=1
    # Enter alternate screen buffer, hide cursor, disable auto-wrap, clear screen
    printf '\033[?1049h\033[?25l\033[?7l\033[2J\033[H'
    term_update_size
    term_compute_layout
}

term_restore() {
    if [[ "$TMD_TERM_ACTIVE" -eq 1 ]]; then
        # Reset attributes, re-enable wrap, show cursor, leave alternate screen
        printf '\033[0m\033[?7h\033[?25h\033[?1049l'
        TMD_TERM_ACTIVE=0
    fi
    if [[ -t 0 ]]; then
        if [[ -n "$TMD_ORIG_STTY" ]]; then
            stty "$TMD_ORIG_STTY" 2>/dev/null || stty sane 2>/dev/null || true
            TMD_ORIG_STTY=""
        fi
        # Always guarantee echo and canonical line mode are restored
        stty echo icanon 2>/dev/null || true
    fi
}

term_update_size() {
    local size rows cols
    if [[ -t 0 ]] && size="$(stty size 2>/dev/null)"; then
        rows="${size%% *}"
        cols="${size##* }"
    else
        rows="$(tput lines 2>/dev/null || echo 24)"
        cols="$(tput cols 2>/dev/null || echo 80)"
    fi
    [[ "$cols" =~ ^[0-9]+$ ]] || cols=80
    [[ "$rows" =~ ^[0-9]+$ ]] || rows=24
    (( cols < 40 )) && cols=40
    (( rows < 15 )) && rows=15
    TERM_COLS="$cols"
    TERM_ROWS="$rows"
}

term_compute_layout() {
    # Top bar: row 1 (height 1)
    # Search bar: row 2 (height 1)
    # Main body: rows 3 .. TERM_ROWS-3 (height = TERM_ROWS - 5)
    # Bottom HUD: rows TERM_ROWS-2 .. TERM_ROWS (height 3)
    local body_h=$(( TERM_ROWS - 5 ))
    (( body_h < 8 )) && body_h=8

    if [[ "$TMD_SHOW_SIDEBAR" -eq 1 && "$TERM_COLS" -ge 72 ]]; then
        # Sidebar width scales with the terminal so long video titles stay readable
        local sw
        case "${TMD_SIDEBAR_SIZE:-1}" in
            0) sw=30 ;;
            2) sw=$(( TERM_COLS * 55 / 100 )) ;;
            *) sw=$(( TERM_COLS * 2 / 5 )) ;;
        esac
        (( sw < 30 )) && sw=30
        (( sw > 90 )) && sw=90
        # Always leave at least 40 columns for the video viewport
        (( TERM_COLS - sw < 40 )) && sw=$(( TERM_COLS - 40 ))
        (( sw < 24 )) && sw=24
        TMD_SIDEBAR_WIDTH="$sw"
        LAYOUT_SIDEBAR_W="$sw"
        LAYOUT_VP_COL=$(( LAYOUT_SIDEBAR_W + 1 ))
        LAYOUT_VP_W=$(( TERM_COLS - LAYOUT_SIDEBAR_W ))
    else
        LAYOUT_SIDEBAR_W=0
        LAYOUT_VP_COL=1
        LAYOUT_VP_W="$TERM_COLS"
    fi

    LAYOUT_VP_ROW=3
    LAYOUT_VP_H="$body_h"

    # Inner canvas inside 1-cell border box
    LAYOUT_CANVAS_COL=$(( LAYOUT_VP_COL + 1 ))
    LAYOUT_CANVAS_ROW=$(( LAYOUT_VP_ROW + 1 ))
    LAYOUT_CANVAS_W=$(( LAYOUT_VP_W - 2 ))
    LAYOUT_CANVAS_H=$(( LAYOUT_VP_H - 2 ))
    (( LAYOUT_CANVAS_W < 10 )) && LAYOUT_CANVAS_W=10
    (( LAYOUT_CANVAS_H < 4 )) && LAYOUT_CANVAS_H=4

    # Video area = canvas capped by quality preset, centered (keeps CPU bounded on big terminals)
    local max_vw max_vh
    case "${TMD_QUALITY:-1}" in
        0) max_vw=56; max_vh=18 ;;
        2) max_vw=9999; max_vh=9999 ;;
        *) max_vw=72; max_vh=22 ;;
    esac
    LAYOUT_VIDEO_W="$LAYOUT_CANVAS_W"
    LAYOUT_VIDEO_H="$LAYOUT_CANVAS_H"
    (( LAYOUT_VIDEO_W > max_vw )) && LAYOUT_VIDEO_W="$max_vw"
    (( LAYOUT_VIDEO_H > max_vh )) && LAYOUT_VIDEO_H="$max_vh"
    LAYOUT_VIDEO_COL=$(( LAYOUT_CANVAS_COL + (LAYOUT_CANVAS_W - LAYOUT_VIDEO_W) / 2 ))
    LAYOUT_VIDEO_ROW=$(( LAYOUT_CANVAS_ROW + (LAYOUT_CANVAS_H - LAYOUT_VIDEO_H) / 2 ))

    LAYOUT_HUD_ROW=$(( TERM_ROWS - 2 ))
}

# Truncate string cleanly to max_len characters
str_truncate() {
    local s="$1"
    local max_len="$2"
    if (( max_len <= 0 )); then
        printf ''
        return
    fi
    if (( ${#s} > max_len )); then
        if (( max_len > 3 )); then
            printf '%s...' "${s:0:$((max_len - 3))}"
        else
            printf '%s' "${s:0:max_len}"
        fi
    else
        printf '%s' "$s"
    fi
}

# In-process (zero-subshell) pad/truncate into $_TMD_FIT
_TMD_FIT=""
_str_fit_var() {
    local s="$1"
    local width="$2"
    if (( width <= 0 )); then
        _TMD_FIT=""
        return
    fi
    if (( ${#s} > width )); then
        if (( width > 3 )); then
            _TMD_FIT="${s:0:$((width - 3))}..."
        else
            _TMD_FIT="${s:0:width}"
        fi
    else
        local pad=$(( width - ${#s} ))
        local spaces=""
        (( pad > 0 )) && printf -v spaces '%*s' "$pad" ''
        _TMD_FIT="${s}${spaces}"
    fi
}

# In-process (zero-subshell) char repeat into $_TMD_REP
_TMD_REP=""
_str_repeat_var() {
    local ch="$1"
    local count="$2"
    if (( count <= 0 )); then
        _TMD_REP=""
        return
    fi
    printf -v _TMD_REP '%*s' "$count" ''
    _TMD_REP="${_TMD_REP// /$ch}"
}

# Pad or truncate string to exact width.
# NOTE: printf '%-*s' pads by BYTES, which misaligns borders when the text has
# multi-byte UTF-8 glyphs (←, ▶, accented titles). We pad by characters instead.
str_fit() {
    _str_fit_var "$1" "$2"
    printf '%s' "$_TMD_FIT"
}

# Repeat a character N times without spawning external processes
str_repeat() {
    _str_repeat_var "$1" "$2"
    printf '%s' "$_TMD_REP"
}

#!/usr/bin/env bash
# Split-pane TUI dashboard renderer, transport HUD, and modal overlays.

[[ -n "${_TMD_TUI_LOADED:-}" ]] && return 0
readonly _TMD_TUI_LOADED=1

tui_mode_label() {
    case "$TMD_MODE" in
        braille_color) printf 'BRAILLE-24BIT' ;;
        braille_mono)  printf 'BRAILLE-MONO' ;;
        ascii_color)   printf 'ASCII-24BIT' ;;
        ascii_mono)    printf 'ASCII-MONO' ;;
        audio)         printf 'AUDIO-FIGLET' ;;
        *)             printf '%s' "${TMD_MODE^^}" ;;
    esac
}

tui_set_status() {
    local msg="$1"
    local ttl="${2:-3}"
    local now_s
    printf -v now_s '%(%s)T' -1
    TMD_STATUS_MSG="$msg"
    TMD_STATUS_UNTIL=$(( now_s + ttl ))
}

tui_draw_topbar() {
    local mode_lbl
    case "$TMD_MODE" in
        braille_color) mode_lbl='BRAILLE-24BIT' ;;
        braille_mono)  mode_lbl='BRAILLE-MONO' ;;
        ascii_color)   mode_lbl='ASCII-24BIT' ;;
        ascii_mono)    mode_lbl='ASCII-MONO' ;;
        audio)         mode_lbl='AUDIO-FIGLET' ;;
        *)             mode_lbl="${TMD_MODE^^}" ;;
    esac

    local left=" ${TMD_NAME} v${TMD_VERSION} // ${TMD_TITLE}"
    local right=""
    if [[ "$TMD_CUR_KIND" == "video" && "$TMD_MODE" != "audio" ]]; then
        local qn=("LITE" "NORM" "HIGH")
        right="MODE:[${mode_lbl}] Q:${qn[TMD_QUALITY]}  FPS:${TMD_MEASURED_FPS}/${TMD_FPS}  A/V:${TMD_CUR_DRIFT_MS}ms  VOL:${TMD_VOLUME}% "
    else
        right="MODE:[${mode_lbl}]  SPEED:${TMD_SPEED}x  VOL:${TMD_VOLUME}% "
    fi

    local avail_left=$(( TERM_COLS - ${#right} - 1 ))
    (( avail_left < 8 )) && avail_left=8
    if (( ${#left} > avail_left )); then
        left="${left:0:$((avail_left - 3))}..."
    fi
    local gap=$(( TERM_COLS - ${#left} - ${#right} ))
    (( gap < 1 )) && gap=1

    _str_repeat_var ' ' "$gap"
    _str_fit_var "${left}${_TMD_REP}${right}" "$TERM_COLS"
    printf '\033[1;1H\033[44;97;1m%s\033[0m' "$_TMD_FIT"
}

tui_draw_searchbar() {
    local right_hint=""
    if [[ "$TMD_IN_YT_MODE" -eq 1 ]]; then
        right_hint=" [L] Local Files  [/] Filter:${TMD_FILTER:-none}  [u] URL "
    else
        right_hint=" [/] Filter:${TMD_FILTER:-none}  [u] Paste URL "
    fi

    local query_disp="${TMD_YT_QUERY:-Press [y] to search YouTube & stream...}"
    local prefix=" Search [y]: "
    local box_w=$(( TERM_COLS - ${#prefix} - ${#right_hint} - 3 ))
    (( box_w < 10 )) && box_w=10

    local field
    field="$(str_fit "$query_disp" "$box_w")"

    local buf=""
    buf+="$(printf '\033[2;1H\033[40;36;1m%s\033[0m' "$prefix")"
    if [[ -n "$TMD_YT_QUERY" ]]; then
        buf+="$(printf '\033[100;97m %s \033[0m' "$field")"
    else
        buf+="$(printf '\033[100;37m %s \033[0m' "$field")"
    fi
    buf+="$(printf '\033[40;90m%s\033[0m' "$(str_fit "$right_hint" "$(( TERM_COLS - ${#prefix} - box_w - 2 ))")")"
    printf '%s' "$buf"
}

# Pure-Bash Esc-aware raw line editor (works without stty icanon).
# Sets TMD_INPUT_RESULT and TMD_INPUT_CANCELLED (0=confirmed, 1=Esc cancelled).
TMD_INPUT_RESULT=""
TMD_INPUT_CANCELLED=0

tui_read_line_raw() {
    local row="$1"
    local col="$2"
    local max_w="$3"
    local buf="${4:-}"
    local bg_seq="${5:-\033[44;97m}"

    TMD_INPUT_RESULT=""
    TMD_INPUT_CANCELLED=0

    local ch="" next=""
    while true; do
        local disp="$buf"
        if (( ${#disp} > max_w - 1 )); then
            disp="${disp:$(( ${#disp} - max_w + 1 ))}"
        fi
        printf '\033[%d;%dH%b%s\033[%d;%dH\033[?25h' \
            "$row" "$col" "$bg_seq" "$(str_fit "$disp" "$max_w")" \
            "$row" "$(( col + ${#disp} ))"

        IFS= read -rsn1 ch || continue
        if [[ "$ch" == $'\e' ]]; then
            # Distinguish standalone Esc from arrow/function escape sequence
            if IFS= read -rsn1 -t 0.02 next; then
                if [[ "$next" == "[" ]]; then
                    IFS= read -rsn1 -t 0.02 _ || true
                fi
                continue
            fi
            TMD_INPUT_CANCELLED=1
            TMD_INPUT_RESULT=""
            printf '\033[0m\033[?25l'
            return 1
        elif [[ "$ch" == "" || "$ch" == $'\n' || "$ch" == $'\r' ]]; then
            TMD_INPUT_RESULT="$buf"
            printf '\033[0m\033[?25l'
            return 0
        elif [[ "$ch" == $'\x7f' || "$ch" == $'\x08' ]]; then
            if (( ${#buf} > 0 )); then
                buf="${buf:0:$(( ${#buf} - 1 ))}"
            fi
        elif [[ "$ch" == $'\x15' ]]; then
            # Ctrl+U clears input line
            buf=""
        elif [[ "$ch" == $'\x03' ]]; then
            # Ctrl+C cancels cleanly
            TMD_INPUT_CANCELLED=1
            TMD_INPUT_RESULT=""
            printf '\033[0m\033[?25l'
            return 1
        elif [[ "$ch" =~ [[:print:]] ]]; then
            buf+="$ch"
        fi
    done
}

# Focus the Row 2 search bar inline and store query in TMD_INPUT_RESULT
tui_focus_searchbar() {
    TMD_INPUT_RESULT=""
    TMD_INPUT_CANCELLED=0
    local prefix=" Search [y]: "
    local right_hint=" [Enter] Search  [Esc] Cancel "
    local box_w=$(( TERM_COLS - ${#prefix} - ${#right_hint} - 4 ))
    (( box_w < 12 )) && box_w=12

    printf '\033[2;1H\033[40;33;1m%s\033[44;97m %s \033[40;90m%s\033[0m' \
        "$prefix" "$(str_repeat ' ' "$box_w")" "$(str_fit "$right_hint" "$(( TERM_COLS - ${#prefix} - box_w - 2 ))")"

    local input_col=$(( ${#prefix} + 2 ))
    tui_read_line_raw 2 "$input_col" "$box_w" "" '\033[44;97m' || true
}

tui_draw_sidebar() {
    (( LAYOUT_SIDEBAR_W <= 0 )) && return 0

    local w="$LAYOUT_SIDEBAR_W"
    local h="$LAYOUT_VP_H"
    local r0="$LAYOUT_VP_ROW"
    local inner_w=$(( w - 2 ))
    local list_h=$(( h - 3 )) # Top border + cwd bar + bottom border
    (( list_h < 1 )) && list_h=1

    local buf="" seg=""
    # Top border
    local hdr=" Files & Queue "
    [[ "$TMD_IN_YT_MODE" -eq 1 ]] && hdr=" YouTube Results "
    local dash_n=$(( inner_w - ${#hdr} ))
    (( dash_n < 0 )) && dash_n=0
    _str_repeat_var '─' "$dash_n"
    printf -v seg '\033[%d;1H\033[0;36m┌%s%s┐\033[0m' "$r0" "$hdr" "$_TMD_REP"
    buf+="$seg"

    # Directory / YouTube query / filter bar
    local cwd_disp="${TMD_CWD##*/}"
    [[ -z "$cwd_disp" ]] && cwd_disp="/"
    if [[ "$TMD_IN_YT_MODE" -eq 1 ]]; then
        cwd_disp="YT: ${TMD_YT_QUERY}"
    fi
    if [[ -n "$TMD_FILTER" ]]; then
        cwd_disp="/${TMD_FILTER}"
    fi
    _str_fit_var "$cwd_disp" "$((inner_w - 1))"
    printf -v seg '\033[%d;1H\033[0;36m│\033[0;33m %s\033[0;36m│\033[0m' "$((r0 + 1))" "$_TMD_FIT"
    buf+="$seg"

    # Maintain scroll window around cursor
    local total=${#TMD_VIEW_INDICES[@]}
    if (( TMD_CURSOR_IDX < TMD_SCROLL_OFFSET )); then
        TMD_SCROLL_OFFSET="$TMD_CURSOR_IDX"
    elif (( TMD_CURSOR_IDX >= TMD_SCROLL_OFFSET + list_h )); then
        TMD_SCROLL_OFFSET=$(( TMD_CURSOR_IDX - list_h + 1 ))
    fi
    (( TMD_SCROLL_OFFSET < 0 )) && TMD_SCROLL_OFFSET=0

    _str_repeat_var ' ' "$inner_w"
    local blank_row="$_TMD_REP"

    local row_i view_idx real_idx item kind label tag prefix entry_txt row_color
    for (( row_i = 0; row_i < list_h; row_i++ )); do
        view_idx=$(( TMD_SCROLL_OFFSET + row_i ))
        local screen_r=$(( r0 + 2 + row_i ))
        if (( view_idx < total )); then
            real_idx="${TMD_VIEW_INDICES[view_idx]}"
            item="${TMD_PLAYLIST[real_idx]}"
            kind="${TMD_PLAYLIST_TYPES[real_idx]}"
            label="${TMD_PLAYLIST_LABELS[real_idx]:-${item##*/}}"

            case "$kind" in
                parent)     tag="[..]"; label="Parent Dir" ;;
                back_local) tag="[← ]"; label="Local Files" ;;
                dir)        tag="[DIR]" ;;
                video)      tag="[VID]" ;;
                audio)      tag="[AUD]" ;;
                yt)         tag="[YT ]" ;;
                stream)     tag="[URL]" ;;
                *)          tag="[---]" ;;
            esac

            if (( real_idx == TMD_ACTIVE_IDX )); then
                prefix="▶"
            else
                prefix=" "
            fi

            _str_fit_var "${prefix}${tag} ${label}" "$inner_w"
            entry_txt="$_TMD_FIT"

            if (( view_idx == TMD_CURSOR_IDX )); then
                printf -v seg '\033[%d;1H\033[0;36m│\033[7;1m%s\033[0m\033[0;36m│\033[0m' "$screen_r" "$entry_txt"
            else
                if (( real_idx == TMD_ACTIVE_IDX )); then
                    row_color='1;32'
                elif [[ "$kind" == "dir" || "$kind" == "parent" || "$kind" == "back_local" ]]; then
                    row_color='1;34'
                elif [[ "$kind" == "yt" ]]; then
                    row_color='0;31'
                else
                    row_color='0;37'
                fi
                printf -v seg '\033[%d;1H\033[0;36m│\033[%sm%s\033[0;36m│\033[0m' "$screen_r" "$row_color" "$entry_txt"
            fi
            buf+="$seg"
        else
            printf -v seg '\033[%d;1H\033[0;36m│%s│\033[0m' "$screen_r" "$blank_row"
            buf+="$seg"
        fi
    done

    # Bottom border
    _str_repeat_var '─' "$inner_w"
    printf -v seg '\033[%d;1H\033[0;36m└%s┘\033[0m' "$((r0 + h - 1))" "$_TMD_REP"
    buf+="$seg"
    printf '\033[?2026h%s\033[?2026l' "$buf"
}

tui_draw_viewport_frame() {
    local r0="$LAYOUT_VP_ROW"
    local c0="$LAYOUT_VP_COL"
    local w="$LAYOUT_VP_W"
    local h="$LAYOUT_VP_H"
    local inner_w=$(( w - 2 ))

    local title=" Viewport "
    if [[ -n "$TMD_CUR_TITLE" ]]; then
        title=" $(str_truncate "$TMD_CUR_TITLE" "$((inner_w - 4))") "
    fi
    local dash_n=$(( inner_w - ${#title} ))
    (( dash_n < 0 )) && dash_n=0

    local buf="" seg=""
    _str_repeat_var '─' "$dash_n"
    printf -v seg '\033[%d;%dH\033[0;36m┌%s%s┐\033[0m' "$r0" "$c0" "$title" "$_TMD_REP"
    buf+="$seg"

    local r
    local right_col=$(( c0 + w - 1 ))
    for (( r = 1; r < h - 1; r++ )); do
        printf -v seg '\033[%d;%dH\033[0;36m│\033[%d;%dH│\033[0m' "$((r0 + r))" "$c0" "$((r0 + r))" "$right_col"
        buf+="$seg"
    done

    _str_repeat_var '─' "$inner_w"
    printf -v seg '\033[%d;%dH\033[0;36m└%s┘\033[0m' "$((r0 + h - 1))" "$c0" "$_TMD_REP"
    buf+="$seg"
    printf '\033[?2026h%s\033[?2026l' "$buf"
}

tui_draw_hud() {
    local r="$LAYOUT_HUD_ROW"
    local w="$TERM_COLS"

    local state_badge state_col
    case "$TMD_CUR_STATE" in
        PLAYING) state_badge="▶ PLAYING"; state_col='\033[1;32m' ;;
        PAUSED)  state_badge="⏸ PAUSED "; state_col='\033[1;33m' ;;
        LOADING) state_badge="⟳ LOADING"; state_col='\033[1;36m' ;;
        *)       state_badge="■ STOPPED"; state_col='\033[0;90m' ;;
    esac

    local cur_t tot_t
    _media_format_time_var "$TMD_CUR_TIME_POS"; cur_t="$_TMD_FMT_TIME"
    _media_format_time_var "$TMD_CUR_DURATION"; tot_t="$_TMD_FMT_TIME"
    local time_str="${cur_t} / ${tot_t}"

    local meta=""
    [[ -n "$TMD_CUR_CODEC" ]] && meta+=" [${TMD_CUR_CODEC}"
    [[ -n "$TMD_CUR_RES" ]] && meta+=" ${TMD_CUR_RES}"
    [[ -n "$meta" ]] && meta+="]"

    local title_area_w=$(( w - ${#state_badge} - ${#time_str} - ${#meta} - 6 ))
    (( title_area_w < 8 )) && title_area_w=8
    local track_lbl="${TMD_CUR_TITLE:-No media loaded}"
    if (( ${#track_lbl} > title_area_w )); then
        if (( title_area_w > 3 )); then
            track_lbl="${track_lbl:0:$((title_area_w - 3))}..."
        else
            track_lbl="${track_lbl:0:title_area_w}"
        fi
    fi

    local line1_right="${meta}  ${time_str} "
    local pad1=$(( w - ${#state_badge} - ${#track_lbl} - ${#line1_right} - 3 ))
    (( pad1 < 1 )) && pad1=1

    # Progress bar on row r+1 (pure-Bash integer math, zero subshells)
    local pct=0 pos_ms dur_ms
    _tmd_ms_var "$TMD_CUR_TIME_POS"; pos_ms="$_TMD_MS"
    _tmd_ms_var "$TMD_CUR_DURATION"; dur_ms="$_TMD_MS"
    if (( dur_ms > 0 )); then
        pct=$(( (pos_ms * 100) / dur_ms ))
        (( pct < 0 )) && pct=0
        (( pct > 100 )) && pct=100
    fi

    local pct_lbl
    printf -v pct_lbl ' %3d%% ' "$pct"
    local bar_w=$(( w - ${#pct_lbl} - 4 ))
    (( bar_w < 10 )) && bar_w=10
    local filled=$(( (bar_w * pct) / 100 ))
    local empty=$(( bar_w - filled ))
    local bar_filled bar_empty bar_str
    _str_repeat_var '█' "$filled"; bar_filled="$_TMD_REP"
    _str_repeat_var '░' "$empty";  bar_empty="$_TMD_REP"
    bar_str="[${bar_filled}${bar_empty}]${pct_lbl}"

    # Bottom hint / toast line on row r+2
    local now_s
    printf -v now_s '%(%s)T' -1
    local line3="" line3_color='\033[0;90m'
    if [[ -n "$TMD_STATUS_MSG" && "$now_s" -le "$TMD_STATUS_UNTIL" ]]; then
        line3=" ⚑ $TMD_STATUS_MSG"
        line3_color='\033[1;33m'
    else
        TMD_STATUS_MSG=""
        line3=" Esc:Hide video  y:YouTube  Space:Play  ←/→:Seek  w:Wider list  Q:Quality  ?:Help  q:Quit"
    fi
    _str_fit_var "$line3" "$w"; line3="$_TMD_FIT"

    local pad1_str bar_fit seg1 seg2 seg3
    _str_repeat_var ' ' "$pad1"; pad1_str="$_TMD_REP"
    _str_fit_var "$bar_str" "$((w - 1))"; bar_fit="$_TMD_FIT"
    printf -v seg1 '\033[%d;1H\033[0m %b%s\033[0m  \033[1;37m%s\033[0m%s\033[0;36m%s\033[0m' \
        "$r" "$state_col" "$state_badge" "$track_lbl" "$pad1_str" "$line1_right"
    printf -v seg2 '\033[%d;1H \033[0;36m%s\033[0m' "$((r + 1))" "$bar_fit"
    printf -v seg3 '\033[%d;1H%b%s\033[0m' "$((r + 2))" "$line3_color" "$line3"

    printf '\033[?2026h%s%s%s\033[?2026l' "$seg1" "$seg2" "$seg3"
}

tui_draw_help_modal() {
    local box_w=64
    (( box_w > TERM_COLS - 4 )) && box_w=$(( TERM_COLS - 4 ))
    local inner_w=$(( box_w - 2 ))
    local -a lines=(
        " KEYBOARD SHORTCUTS"
        ""
        " Navigation & Library"
        "   Up / Down (j/k)  : Move playlist cursor"
        "   Enter            : Open folder or play selected item"
        "   n / p            : Play next / previous track"
        "   /                : Filter current list"
        "   y                : Search YouTube (yt-dlp) & stream"
        "   u                : Stream direct YouTube / media URL"
        "   L                : Return to local directory browser"
        "   b / Tab          : Toggle file browser sidebar"
        "   w                : Sidebar width (narrow/medium/wide)"
        ""
        " Playback & Rendering"
        "   Space            : Play / Pause"
        "   Left / Right     : Seek -5s / +5s"
        "   [ / ]            : Seek -30s / +30s"
        "   + / -            : Volume +5% / -5%"
        "   < / >            : Playback speed -0.25x / +0.25x"
        "   m                : Cycle mode (Braille/Mono/ASCII/Audio)"
        "   v / Esc          : Hide video pixels (audio keeps playing)"
        "   Q                : Video quality (LITE / NORMAL / HIGH)"
        "   s                : Stop playback"
        "   ? / q            : Toggle this help / Quit TMD"
    )
    local box_h=$(( ${#lines[@]} + 2 ))
    local r0=$(( (TERM_ROWS - box_h) / 2 ))
    local c0=$(( (TERM_COLS - box_w) / 2 ))
    (( r0 < 2 )) && r0=2
    (( c0 < 1 )) && c0=1

    local buf=""
    local hdr=" TMD Help "
    local dash_n=$(( inner_w - ${#hdr} ))
    buf+="$(printf '\033[%d;%dH\033[1;36m┌%s%s┐\033[0m' "$r0" "$c0" "$hdr" "$(str_repeat '─' "$dash_n")")"
    local i
    for (( i = 0; i < ${#lines[@]}; i++ )); do
        buf+="$(printf '\033[%d;%dH\033[1;36m│\033[40;97m%s\033[0;1;36m│\033[0m' \
            "$((r0 + 1 + i))" "$c0" "$(str_fit "${lines[i]}" "$inner_w")")"
    done
    buf+="$(printf '\033[%d;%dH\033[1;36m└%s┘\033[0m' "$((r0 + box_h - 1))" "$c0" "$(str_repeat '─' "$inner_w")")"
    printf '\033[?2026h%s\033[?2026l' "$buf"
}

# Show centered text prompt modal and store entered text in TMD_INPUT_RESULT.
tui_prompt_modal() {
    TMD_INPUT_RESULT=""
    local title="$1"
    local prompt_lbl="$2"
    local default_val="${3:-}"

    local box_w=64
    (( box_w > TERM_COLS - 4 )) && box_w=$(( TERM_COLS - 4 ))
    local inner_w=$(( box_w - 2 ))
    local r0=$(( (TERM_ROWS - 5) / 2 ))
    local c0=$(( (TERM_COLS - box_w) / 2 ))

    local hdr=" ${title} "
    local dash_n=$(( inner_w - ${#hdr} ))
    (( dash_n < 0 )) && dash_n=0

    printf '\033[%d;%dH\033[1;36m┌%s%s┐\033[0m' "$r0" "$c0" "$hdr" "$(str_repeat '─' "$dash_n")"
    printf '\033[%d;%dH\033[1;36m│\033[40;33m%s\033[0;1;36m│\033[0m' "$((r0 + 1))" "$c0" "$(str_fit " $prompt_lbl" "$inner_w")"
    printf '\033[%d;%dH\033[1;36m│\033[40;97m%s\033[0;1;36m│\033[0m' "$((r0 + 2))" "$c0" "$(str_fit " > $default_val" "$inner_w")"
    printf '\033[%d;%dH\033[1;36m│\033[40;90m%s\033[0;1;36m│\033[0m' "$((r0 + 3))" "$c0" "$(str_fit " [Enter] Confirm   [Esc] Cancel   [Ctrl+U] Clear" "$inner_w")"
    printf '\033[%d;%dH\033[1;36m└%s┘\033[0m' "$((r0 + 4))" "$c0" "$(str_repeat '─' "$inner_w")"

    tui_read_line_raw "$((r0 + 2))" "$((c0 + 4))" "$((inner_w - 4))" "$default_val" '\033[40;97m' || true
}

tui_redraw_all() {
    term_compute_layout
    printf '\033[2J'
    tui_draw_topbar
    tui_draw_searchbar
    tui_draw_sidebar
    tui_draw_viewport_frame
    tui_draw_hud
    if [[ "$TMD_SHOW_HELP" -eq 1 ]]; then
        tui_draw_help_modal
    elif [[ "$TMD_MODE" == "audio" || "$TMD_CUR_KIND" != "video" ]]; then
        render_draw_audio_dashboard
    fi
}

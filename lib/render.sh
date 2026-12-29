#!/usr/bin/env bash
# Video frame pipeline manager (ffmpeg -> od -> render.awk) and A/V clock sync,
# plus pure-Bash Figlet & animated spectrum renderer for audio-only playback.

[[ -n "${_TMD_RENDER_LOADED:-}" ]] && return 0
readonly _TMD_RENDER_LOADED=1

TMD_RENDER_PID=""
TMD_FRAME_FD=""
TMD_STREAM_START_POS="0"
TMD_FRAMES_CONSUMED=0
TMD_FPS_WINDOW_COUNT=0
TMD_FPS_WINDOW_TS=0
TMD_LAST_RESYNC_TS=0

# Locate render.awk relative to this module
TMD_RENDER_AWK="${BASH_SOURCE[0]%/*}/render.awk"

render_fifo_init() {
    mkdir -p "$TMD_RUNTIME_DIR"
    if [[ ! -p "$TMD_FRAME_FIFO" ]]; then
        rm -f "$TMD_FRAME_FIFO"
        mkfifo "$TMD_FRAME_FIFO"
    fi
    if [[ -z "$TMD_FRAME_FD" ]]; then
        exec 3<>"$TMD_FRAME_FIFO"
        TMD_FRAME_FD=3
    fi
}

render_fifo_drain() {
    [[ -z "$TMD_FRAME_FD" ]] && return 0
    local _discard
    while IFS= read -r -t 0 <&"$TMD_FRAME_FD" 2>/dev/null; do
        IFS= read -r -t 0.01 _discard <&"$TMD_FRAME_FD" || break
    done
}

render_stop() {
    if [[ -n "$TMD_RENDER_PID" ]]; then
        # Terminate child pipeline (ffmpeg, stdbuf/od, awk) cleanly
        pkill -TERM -P "$TMD_RENDER_PID" 2>/dev/null || true
        kill -TERM "$TMD_RENDER_PID" 2>/dev/null || true
        local i
        for (( i = 0; i < 6; i++ )); do
            kill -0 "$TMD_RENDER_PID" 2>/dev/null || break
            sleep 0.02
        done
        pkill -KILL -P "$TMD_RENDER_PID" 2>/dev/null || true
        kill -KILL "$TMD_RENDER_PID" 2>/dev/null || true
        wait "$TMD_RENDER_PID" 2>/dev/null || true
        TMD_RENDER_PID=""
    fi
    render_fifo_drain
    TMD_FRAMES_CONSUMED=0
    TMD_MEASURED_FPS=0
}

render_fifo_close() {
    render_stop
    if [[ -n "$TMD_FRAME_FD" ]]; then
        exec 3>&- 2>/dev/null || true
        TMD_FRAME_FD=""
    fi
    rm -f "$TMD_FRAME_FIFO"
}

# Start video decoding pipeline at exact start_pos seconds
render_start() {
    local source="$1"
    local start_pos="${2:-0}"

    render_stop
    [[ -z "$source" ]] && return 1
    [[ "$TMD_MODE" == "audio" || "$TMD_CUR_KIND" != "video" ]] && return 0

    render_fifo_init

    local w="${LAYOUT_VIDEO_W:-$LAYOUT_CANVAS_W}"
    local h="${LAYOUT_VIDEO_H:-$LAYOUT_CANVAS_H}"
    local row="${LAYOUT_VIDEO_ROW:-$LAYOUT_CANVAS_ROW}"
    local col="${LAYOUT_VIDEO_COL:-$LAYOUT_CANVAS_COL}"
    local fps="$TMD_FPS"
    local mode="$TMD_MODE"

    local pw ph vf_chain
    if [[ "$mode" == "braille_color" || "$mode" == "braille_mono" ]]; then
        pw=$(( w * 2 ))
        ph=$(( h * 4 ))
        vf_chain="fps=${fps},scale=${pw}:${ph}:force_original_aspect_ratio=decrease:flags=fast_bilinear,pad=${pw}:${ph}:(ow-iw)/2:(oh-ih)/2:black"
    else
        pw="$w"
        ph="$h"
        local ph2=$(( ph * 2 ))
        vf_chain="fps=${fps},scale=${pw}:${ph2}:force_original_aspect_ratio=decrease:flags=fast_bilinear,scale=iw:max(1\\,trunc(ih/2)):flags=fast_bilinear,pad=${pw}:${ph}:(ow-iw)/2:(oh-ih)/2:black"
    fi

    local od_width=$(( pw * 3 ))
    TMD_STREAM_START_POS="$start_pos"
    TMD_FRAMES_CONSUMED=0
    TMD_FPS_WINDOW_COUNT=0
    printf -v TMD_FPS_WINDOW_TS '%(%s)T' -1
    TMD_LAST_RESYNC_TS="$TMD_FPS_WINDOW_TS"

    tmd_log "INFO" "render_start mode=$mode ${w}x${h} (px=${pw}x${ph}) ss=$start_pos fps=$fps"

    local -a net_opts=()
    if [[ "$source" =~ ^https?:// ]]; then
        net_opts=(-reconnect 1 -reconnect_streamed 1 -reconnect_delay_max 5)
    fi

    (
        set -o pipefail
        ffmpeg -nostdin -hide_banner -loglevel error \
            "${net_opts[@]}" \
            -ss "$start_pos" -i "$source" \
            -an -sn -dn \
            -vf "$vf_chain" \
            -f rawvideo -pix_fmt rgb24 - </dev/null 2>/dev/null \
        | stdbuf -oL od -An -tu1 -w"$od_width" -v 2>/dev/null \
        | LC_ALL=C awk \
            -v mode="$mode" \
            -v width="$w" \
            -v height="$h" \
            -v origin_row="$row" \
            -v origin_col="$col" \
            -f "$TMD_RENDER_AWK" >"$TMD_FRAME_FIFO" 2>/dev/null
    ) &
    TMD_RENDER_PID=$!
}

# Convert "12.345" seconds -> integer ms into $_TMD_MS without forking a subshell
_TMD_MS=0
_tmd_ms_var() {
    local val="${1:-0}"
    if [[ "$val" =~ ^([0-9]+)(\.([0-9]+))?$ ]]; then
        local frac="${BASH_REMATCH[3]:-}000"
        _TMD_MS=$(( 10#${BASH_REMATCH[1]} * 1000 + 10#${frac:0:3} ))
    else
        _TMD_MS=0
    fi
}

# Step the video renderer synced to mpv's audio clock (TMD_CUR_TIME_POS).
# Returns 0 if a frame was drawn, 1 otherwise.
render_step_video() {
    [[ -z "$TMD_RENDER_PID" || -z "$TMD_FRAME_FD" ]] && return 1
    [[ "$TMD_CUR_PAUSED" -eq 1 ]] && return 1
    [[ "$TMD_MODE" == "audio" || "$TMD_CUR_KIND" != "video" ]] && return 1

    # Check if at least one rendered frame is waiting in the FIFO
    IFS= read -r -t 0 <&"$TMD_FRAME_FD" 2>/dev/null || return 1

    local frame_line=""
    IFS= read -r -t 0.5 frame_line <&"$TMD_FRAME_FD" || return 1
    (( TMD_FRAMES_CONSUMED++ ))

    # Compute A/V sync drift in milliseconds in pure Bash (no subshell forks per frame)
    local start_ms audio_ms video_ms drift_ms
    _tmd_ms_var "$TMD_STREAM_START_POS"; start_ms="$_TMD_MS"
    _tmd_ms_var "$TMD_CUR_TIME_POS";     audio_ms="$_TMD_MS"
    video_ms=$(( start_ms + (TMD_FRAMES_CONSUMED * 1000) / TMD_FPS ))
    drift_ms=$(( audio_ms - video_ms ))

    # Severely out of sync (>1800ms): avoid infinite restart loops on cold start
    # by requiring >= 6 consumed frames and a 4s cooldown between auto-resyncs.
    local now_resync_s
    printf -v now_resync_s '%(%s)T' -1
    if (( TMD_FRAMES_CONSUMED > 5 && (now_resync_s - TMD_LAST_RESYNC_TS) >= 4 )) \
       && (( drift_ms > 1800 || drift_ms < -1800 )); then
        TMD_LAST_RESYNC_TS="$now_resync_s"
        (( TMD_RESYNC_COUNT++ ))
        if (( drift_ms > 0 && TMD_FPS > TMD_MIN_FPS )); then
            TMD_FPS=$(( TMD_FPS - 3 ))
            (( TMD_FPS < TMD_MIN_FPS )) && TMD_FPS="$TMD_MIN_FPS"
            tui_set_status "Video lagging — auto-lowered to ${TMD_FPS} FPS (press Q for lighter quality)" 4
        fi
        tmd_log "WARN" "A/V drift ${drift_ms}ms; resync #${TMD_RESYNC_COUNT} at fps=${TMD_FPS}"
        render_start "$TMD_CUR_STREAM_URL" "$TMD_CUR_TIME_POS"
        return 1
    fi

    # If lagging >120ms and newer frames are already queued, fast-forward to latest frame
    local skipped=0
    while (( drift_ms > 120 && skipped < 8 )); do
        IFS= read -r -t 0 <&"$TMD_FRAME_FD" 2>/dev/null || break
        local next_line=""
        IFS= read -r -t 0.5 next_line <&"$TMD_FRAME_FD" || break
        frame_line="$next_line"
        (( TMD_FRAMES_CONSUMED++ ))
        (( skipped++ ))
        video_ms=$(( start_ms + (TMD_FRAMES_CONSUMED * 1000) / TMD_FPS ))
        drift_ms=$(( audio_ms - video_ms ))
    done
    TMD_CUR_DRIFT_MS="$drift_ms"

    # Guard against partial/truncated lines if a read was interrupted
    [[ "$frame_line" == $'\033[?2026h'*$'\033[?2026l' ]] || return 1

    # If slightly ahead (<-45ms), pause briefly before blitting
    if (( drift_ms < -45 )); then
        sleep 0.02
    fi

    printf '%s' "$frame_line"

    # Update measured FPS once per second
    (( TMD_FPS_WINDOW_COUNT++ ))
    local now_s
    printf -v now_s '%(%s)T' -1
    if (( now_s > TMD_FPS_WINDOW_TS )); then
        TMD_MEASURED_FPS="$TMD_FPS_WINDOW_COUNT"
        TMD_FPS_WINDOW_COUNT=0
        TMD_FPS_WINDOW_TS="$now_s"
    fi
    return 0
}

# Clear inner viewport canvas area (zero subshells)
render_clear_canvas() {
    _str_repeat_var ' ' "$LAYOUT_CANVAS_W"
    local blank="$_TMD_REP"
    local r buf="" seg=""
    for (( r = 0; r < LAYOUT_CANVAS_H; r++ )); do
        printf -v seg '\033[%d;%dH%s' "$((LAYOUT_CANVAS_ROW + r))" "$LAYOUT_CANVAS_COL" "$blank"
        buf+="$seg"
    done
    printf '\033[?2026h%s\033[?2026l' "$buf"
}

# Render Audio-Only / Welcome dashboard inside the main canvas using Figlet + Spectrum
render_draw_audio_dashboard() {
    local w="$LAYOUT_CANVAS_W"
    local h="$LAYOUT_CANVAS_H"
    local r0="$LAYOUT_CANVAS_ROW"
    local c0="$LAYOUT_CANVAS_COL"

    if [[ -z "$TMD_CUR_SOURCE" ]]; then
        render_clear_canvas
        local mid_r=$(( r0 + (h / 2) - 4 ))
        (( mid_r < r0 )) && mid_r="$r0"
        figlet_draw_centered "$mid_r" "$c0" "$w" "TMD PLAYER" '\033[1;36m'

        local msg1="Pure-Bash Terminal Media Dashboard"
        local msg2="Press [y] to Search YouTube  |  [Enter] Play File  |  [u] Paste URL  |  [?] Help"
        local p1=$(( (w - ${#msg1}) / 2 ))
        local p2=$(( (w - ${#msg2}) / 2 ))
        (( p1 < 0 )) && p1=0
        (( p2 < 0 )) && p2=0
        printf '\033[%d;%dH\033[1;37m%s\033[0m' "$((mid_r + 6))" "$((c0 + p1))" "$(str_truncate "$msg1" "$w")"
        printf '\033[%d;%dH\033[0;90m%s\033[0m' "$((mid_r + 8))" "$((c0 + p2))" "$(str_truncate "$msg2" "$w")"
        return 0
    fi

    # Draw Figlet title banner at top of canvas
    local banner_title="${TMD_CUR_TITLE%.*}"
    banner_title="${banner_title//_/ }"
    figlet_draw_centered "$((r0 + 1))" "$c0" "$w" "$banner_title" '\033[1;36m'

    # Metadata summary line
    local info_r=$(( r0 + 7 ))
    if (( info_r < r0 + h - 2 )); then
        local meta="KIND: ${TMD_CUR_KIND^^}  |  CODEC: ${TMD_CUR_CODEC:-unknown}  |  SPEED: ${TMD_SPEED}x  |  VOL: ${TMD_VOLUME}%"
        meta="$(str_truncate "$meta" "$w")"
        local mp=$(( (w - ${#meta}) / 2 ))
        (( mp < 0 )) && mp=0
        printf '\033[%d;%dH\033[0;33m%s\033[0m' "$info_r" "$((c0 + mp))" "$meta"
    fi

    # Animated ASCII/Unicode spectrum visualizer driven by playback position
    local spec_top=$(( r0 + 9 ))
    local spec_h=$(( h - 10 ))
    (( spec_h > 8 )) && spec_h=8
    if (( spec_h >= 3 )); then
        local bars=$(( w - 8 ))
        (( bars > 48 )) && bars=48
        (( bars < 8 )) && bars=8
        local spec_col=$(( c0 + (w - bars) / 2 ))
        local active=1
        [[ "$TMD_CUR_PAUSED" -eq 1 || "$TMD_CUR_STATE" == "STOPPED" ]] && active=0

        local spec_out
        spec_out="$(LC_ALL=C awk -v t="$TMD_CUR_TIME_POS" -v bars="$bars" -v sh="$spec_h" -v sr="$spec_top" -v sc="$spec_col" -v act="$active" '
            BEGIN {
                split("▁ ▂ ▃ ▄ ▅ ▆ ▇ █", blk, " ")
                out = "\033[?2026h"
                for (b = 0; b < bars; b++) {
                    if (act == 0) {
                        val = 0.08
                    } else {
                        w1 = sin(t * 5.2 + b * 0.45)
                        w2 = cos(t * 8.7 - b * 0.28)
                        w3 = sin(t * 13.1 + b * 0.9)
                        val = 0.48 + 0.24 * w1 + 0.16 * w2 + 0.12 * w3
                        if (val < 0.05) val = 0.05
                        if (val > 1.0) val = 1.0
                    }
                    bar_h = val * sh
                    for (row = 0; row < sh; row++) {
                        y_from_bot = sh - 1 - row
                        fill = bar_h - y_from_bot
                        if (fill >= 1.0) {
                            ch = blk[8]
                        } else if (fill <= 0.0) {
                            ch = " "
                        } else {
                            idx = int(fill * 8) + 1
                            if (idx < 1) idx = 1
                            if (idx > 8) idx = 8
                            ch = blk[idx]
                        }
                        if (row < sh * 0.3) color = "\033[1;33m"
                        else if (row < sh * 0.65) color = "\033[1;32m"
                        else color = "\033[1;36m"
                        out = out sprintf("\033[%d;%dH%s%s", sr + row, sc + b, color, ch)
                    }
                }
                printf "%s\033[0m\033[?2026l", out
            }')"
        printf '%s' "$spec_out"
    fi
}

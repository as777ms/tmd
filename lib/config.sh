#!/usr/bin/env bash
# Global configuration, constants, and mutable runtime state for TMD.

# Guard against double-sourcing
[[ -n "${_TMD_CONFIG_LOADED:-}" ]] && return 0
readonly _TMD_CONFIG_LOADED=1

readonly TMD_VERSION="1.0.0"
readonly TMD_NAME="TMD"
readonly TMD_TITLE="Terminal Media Dashboard"

# Runtime paths (XDG-compliant when writable, with TMPDIR /tmp fallback)
if [[ -n "${XDG_RUNTIME_DIR:-}" && -d "$XDG_RUNTIME_DIR" && -w "$XDG_RUNTIME_DIR" ]]; then
    TMD_RUNTIME_DIR="$XDG_RUNTIME_DIR/tmd-$$"
else
    TMD_RUNTIME_DIR="${TMPDIR:-/tmp}/tmd-$$"
fi
TMD_IPC_SOCK="$TMD_RUNTIME_DIR/mpv.sock"
TMD_FRAME_FIFO="$TMD_RUNTIME_DIR/frames.pipe"
TMD_LOG_FILE="${TMD_LOG_FILE:-$TMD_RUNTIME_DIR/tmd.log}"
TMD_DEBUG="${TMD_DEBUG:-0}"

# Playback defaults
TMD_DEFAULT_FPS=12
TMD_DEFAULT_VOLUME=80
TMD_DEFAULT_MODE="braille_color"
TMD_SEEK_STEP=5
TMD_SEEK_BIG_STEP=30
TMD_VOLUME_STEP=5
TMD_SIDEBAR_WIDTH=30   # Recomputed by term_compute_layout from TMD_SIDEBAR_SIZE
TMD_SIDEBAR_SIZE=1     # 0 = narrow | 1 = medium | 2 = wide   (cycle with 'w')
TMD_MIN_FPS=5          # Adaptive quality never drops below this

# Video quality presets (cycle with 'Q'). The video is rendered at most this
# many terminal cells wide/tall and centered in the viewport. Smaller = lighter CPU.
#   0 = LITE   (56 x 18)   -> laptops on battery, SSH, slow terminals (~12+ FPS)
#   1 = NORMAL (72 x 22)   -> default, smooth on most machines (~9-12 FPS)
#   2 = HIGH   (full viewport)
TMD_QUALITY=1
TMD_RESYNC_COUNT=0

# Mutable runtime state
TMD_MODE="$TMD_DEFAULT_MODE"       # braille_color | braille_mono | ascii_color | ascii_mono | audio
TMD_VIDEO_MODE="$TMD_DEFAULT_MODE" # Last selected video render mode
TMD_FPS="$TMD_DEFAULT_FPS"
TMD_VOLUME="$TMD_DEFAULT_VOLUME"
TMD_SPEED="1.0"
TMD_SHOW_SIDEBAR=1
TMD_SHOW_HELP=0
TMD_RESIZED=0
TMD_RUNNING=1

# Current media & playlist state
TMD_CWD="${PWD}"
TMD_FILTER=""
TMD_YT_QUERY=""
TMD_IN_YT_MODE=0
TMD_PLAYLIST=()        # Full paths or URLs in active directory/queue
TMD_PLAYLIST_TYPES=()  # "video" | "audio" | "stream" | "yt" | "dir" | "parent" | "back_local"
TMD_PLAYLIST_LABELS=() # Human-readable display labels for sidebar
TMD_VIEW_INDICES=()    # Indices into TMD_PLAYLIST matching TMD_FILTER
TMD_CURSOR_IDX=0       # Selected index inside TMD_VIEW_INDICES
TMD_SCROLL_OFFSET=0
TMD_ACTIVE_IDX=-1      # Currently loaded index in TMD_PLAYLIST

TMD_CUR_SOURCE=""      # Original path or URL
TMD_CUR_STREAM_URL=""  # Resolved video/muxed stream URL for ffmpeg/probe
TMD_CUR_AUDIO_URL=""   # Resolved audio stream URL for mpv (matches STREAM_URL if muxed)
TMD_CUR_TITLE=""
TMD_CUR_KIND="none"    # none | video | audio
TMD_CUR_CODEC=""
TMD_CUR_RES=""
TMD_CUR_DURATION="0"
TMD_CUR_TIME_POS="0"
TMD_CUR_PAUSED=0
TMD_CUR_STATE="STOPPED" # STOPPED | PLAYING | PAUSED | LOADING
TMD_CUR_DRIFT_MS=0
TMD_MEASURED_FPS=0
TMD_STATUS_MSG=""
TMD_STATUS_UNTIL=0

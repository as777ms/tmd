#!/usr/bin/env bash
# Media discovery, playlist filtering, ffprobe metadata inspection, and yt-dlp resolution.

[[ -n "${_TMD_MEDIA_LOADED:-}" ]] && return 0
readonly _TMD_MEDIA_LOADED=1

media_classify_ext() {
    local path="$1"
    local lower="${path,,}"
    local ext="${lower##*.}"
    case "$ext" in
        mp4|mkv|webm|avi|mov|m4v|flv|wmv|ts|mpg|mpeg|ogv)
            printf 'video'
            ;;
        mp3|flac|wav|ogg|opus|m4a|aac|wma|aiff|alac)
            printf 'audio'
            ;;
        *)
            printf ''
            ;;
    esac
}

media_is_url() {
    local s="$1"
    [[ "$s" =~ ^https?:// || "$s" =~ ^rtsp:// || "$s" =~ ^rtmp:// ]]
}

# Convert decimal seconds (e.g. "12.345") to integer milliseconds in pure Bash
media_time_to_ms() {
    local val="${1:-0}"
    if [[ "$val" =~ ^([0-9]+)(\.([0-9]+))?$ ]]; then
        local sec="${BASH_REMATCH[1]}"
        local frac="${BASH_REMATCH[3]:-}000"
        local ms_part="${frac:0:3}"
        printf '%d' $(( 10#$sec * 1000 + 10#$ms_part ))
    else
        printf '0'
    fi
}

# Format floating or integer seconds into $_TMD_FMT_TIME (zero subshells)
_TMD_FMT_TIME="00:00"
_media_format_time_var() {
    local raw="${1:-0}"
    local secs="${raw%%.*}"
    [[ "$secs" =~ ^[0-9]+$ ]] || secs=0

    local h=$(( secs / 3600 ))
    local m=$(( (secs % 3600) / 60 ))
    local s=$(( secs % 60 ))

    if (( h > 0 )); then
        printf -v _TMD_FMT_TIME '%02d:%02d:%02d' "$h" "$m" "$s"
    else
        printf -v _TMD_FMT_TIME '%02d:%02d' "$m" "$s"
    fi
}

# Format floating or integer seconds as MM:SS or HH:MM:SS
media_format_time() {
    _media_format_time_var "${1:-0}"
    printf '%s' "$_TMD_FMT_TIME"
}

# Scan a directory into TMD_PLAYLIST, TMD_PLAYLIST_TYPES, and TMD_PLAYLIST_LABELS
media_scan_dir() {
    local dir="$1"
    [[ -d "$dir" ]] || return 1

    dir="$(cd "$dir" 2>/dev/null && pwd)" || return 1
    TMD_CWD="$dir"
    TMD_IN_YT_MODE=0
    TMD_PLAYLIST=()
    TMD_PLAYLIST_TYPES=()
    TMD_PLAYLIST_LABELS=()

    # Parent directory entry unless at filesystem root
    if [[ "$dir" != "/" ]]; then
        TMD_PLAYLIST+=("${dir%/*}")
        [[ -z "${TMD_PLAYLIST[0]}" ]] && TMD_PLAYLIST[0]="/"
        TMD_PLAYLIST_TYPES+=("parent")
        TMD_PLAYLIST_LABELS+=("Parent Dir")
    fi

    local -a dirs=()
    local -a files=()
    local entry base kind

    while IFS= read -r -d '' entry; do
        base="${entry##*/}"
        [[ "$base" == .* ]] && continue
        if [[ -d "$entry" ]]; then
            dirs+=("$entry")
        elif [[ -f "$entry" ]]; then
            kind="$(media_classify_ext "$entry")"
            [[ -n "$kind" ]] && files+=("$entry")
        fi
    done < <(find "$dir" -maxdepth 1 -mindepth 1 -print0 2>/dev/null | sort -z)

    for entry in "${dirs[@]}"; do
        TMD_PLAYLIST+=("$entry")
        TMD_PLAYLIST_TYPES+=("dir")
        TMD_PLAYLIST_LABELS+=("${entry##*/}")
    done
    for entry in "${files[@]}"; do
        TMD_PLAYLIST+=("$entry")
        TMD_PLAYLIST_TYPES+=("$(media_classify_ext "$entry")")
        TMD_PLAYLIST_LABELS+=("${entry##*/}")
    done

    media_apply_filter
}

# Rebuild TMD_VIEW_INDICES from TMD_PLAYLIST using TMD_FILTER
media_apply_filter() {
    TMD_VIEW_INDICES=()
    local q="${TMD_FILTER,,}"
    local i item label
    for (( i = 0; i < ${#TMD_PLAYLIST[@]}; i++ )); do
        item="${TMD_PLAYLIST[i]}"
        label="${TMD_PLAYLIST_LABELS[i]:-${item##*/}}"
        [[ "${TMD_PLAYLIST_TYPES[i]}" == "parent" ]] && label=".."
        if [[ -z "$q" || "${label,,}" == *"$q"* ]]; then
            TMD_VIEW_INDICES+=("$i")
        fi
    done

    local count=${#TMD_VIEW_INDICES[@]}
    if (( count == 0 )); then
        TMD_CURSOR_IDX=0
        TMD_SCROLL_OFFSET=0
    elif (( TMD_CURSOR_IDX >= count )); then
        TMD_CURSOR_IDX=$(( count - 1 ))
    fi
}

TMD_LAST_MEDIA_ERR=""
TMD_RESOLVED_VIDEO_URL=""
TMD_RESOLVED_AUDIO_URL=""
TMD_RESOLVED_TITLE=""

# Probe media streams via ffprobe to detect video presence, codec, and duration
media_probe() {
    local src="$1"
    TMD_CUR_CODEC=""
    TMD_CUR_RES=""

    local fallback_kind
    fallback_kind="$(media_classify_ext "$src")"
    [[ -z "$fallback_kind" ]] && fallback_kind="video"

    if ! command -v ffprobe >/dev/null 2>&1; then
        TMD_CUR_KIND="$fallback_kind"
        return 0
    fi

    local probe_out
    probe_out="$(ffprobe -v error -show_entries stream=codec_type,codec_name,width,height \
        -show_entries format=duration \
        -of default=noprint_wrappers=1 "$src" </dev/null 2>/dev/null || true)"

    if [[ -z "$probe_out" ]]; then
        TMD_CUR_KIND="$fallback_kind"
        return 0
    fi

    local has_video=0 has_audio=0 v_codec="" a_codec="" w="" h="" dur=""
    local line cur_type=""
    while IFS= read -r line; do
        case "$line" in
            codec_type=video) has_video=1; cur_type="video" ;;
            codec_type=audio) has_audio=1; cur_type="audio" ;;
            codec_name=*)
                if [[ "$cur_type" == "video" && -z "$v_codec" ]]; then
                    v_codec="${line#codec_name=}"
                elif [[ "$cur_type" == "audio" && -z "$a_codec" ]]; then
                    a_codec="${line#codec_name=}"
                fi
                ;;
            width=*)
                [[ "$cur_type" == "video" && -z "$w" ]] && w="${line#width=}"
                ;;
            height=*)
                [[ "$cur_type" == "video" && -z "$h" ]] && h="${line#height=}"
                ;;
            duration=*)
                dur="${line#duration=}"
                [[ "$dur" =~ ^[0-9]+(\.[0-9]+)?$ ]] && TMD_CUR_DURATION="$dur"
                ;;
        esac
    done <<< "$probe_out"

    if (( has_video == 1 )); then
        TMD_CUR_KIND="video"
        TMD_CUR_CODEC="${v_codec:-video}"
        [[ -n "$w" && -n "$h" ]] && TMD_CUR_RES="${w}x${h}"
    elif (( has_audio == 1 )); then
        TMD_CUR_KIND="audio"
        TMD_CUR_CODEC="${a_codec:-audio}"
    else
        TMD_CUR_KIND="$fallback_kind"
    fi
}

# Resolve a stream/YouTube URL via yt-dlp when needed.
# Sets TMD_RESOLVED_VIDEO_URL, TMD_RESOLVED_AUDIO_URL, TMD_RESOLVED_TITLE
# (and TMD_LAST_MEDIA_ERR on failure).
media_resolve_url() {
    local url="$1"
    TMD_LAST_MEDIA_ERR=""
    TMD_RESOLVED_VIDEO_URL=""
    TMD_RESOLVED_AUDIO_URL=""
    TMD_RESOLVED_TITLE=""

    local direct_ext
    direct_ext="$(media_classify_ext "${url%%\?*}")"
    if [[ -n "$direct_ext" ]]; then
        TMD_RESOLVED_VIDEO_URL="$url"
        TMD_RESOLVED_AUDIO_URL="$url"
        TMD_RESOLVED_TITLE="${url##*/}"
        return 0
    fi

    if ! command -v yt-dlp >/dev/null 2>&1; then
        TMD_RESOLVED_VIDEO_URL="$url"
        TMD_RESOLVED_AUDIO_URL="$url"
        TMD_RESOLVED_TITLE="$url"
        return 0
    fi

    local out="" err_file=""
    err_file="${TMD_RUNTIME_DIR:-/tmp}/yt_err_$$.log"
    mkdir -p "${TMD_RUNTIME_DIR:-/tmp}" 2>/dev/null || true

    # Try 1: Single muxed or split <=720p stream
    out="$(yt-dlp --no-playlist --no-warnings \
        -f 'b[height<=720]/bv*[height<=720]+ba/b' \
        --get-title --get-url "$url" </dev/null 2>"$err_file" || true)"

    # Try 2: Default yt-dlp format selection (no -f constraint)
    if [[ -z "$out" ]]; then
        out="$(yt-dlp --no-playlist --no-warnings \
            --get-title --get-url "$url" </dev/null 2>"$err_file" || true)"
    fi

    # Try 3: Alternative YouTube clients (tv / android_vr / ios) to bypass web SABR gate
    if [[ -z "$out" ]]; then
        out="$(yt-dlp --no-playlist --no-warnings \
            --extractor-args 'youtube:player_client=tv,android_vr,ios' \
            -f 'b[height<=720]/b' \
            --get-title --get-url "$url" </dev/null 2>"$err_file" || true)"
    fi

    if [[ -z "$out" ]]; then
        if [[ -s "$err_file" ]]; then
            TMD_LAST_MEDIA_ERR="$(grep -m1 -E 'ERROR:|WARNING:' "$err_file" || head -n 1 "$err_file")"
            tmd_log "ERROR" "yt-dlp failed for $url: $TMD_LAST_MEDIA_ERR"
        fi
        rm -f "$err_file"
        return 1
    fi
    rm -f "$err_file"

    local title video_url audio_url
    title="$(printf '%s\n' "$out" | sed -n '1p')"
    video_url="$(printf '%s\n' "$out" | sed -n '2p')"
    audio_url="$(printf '%s\n' "$out" | sed -n '3p')"
    [[ -z "$video_url" ]] && return 1
    [[ -z "$audio_url" ]] && audio_url="$video_url"

    TMD_RESOLVED_VIDEO_URL="$video_url"
    TMD_RESOLVED_AUDIO_URL="$audio_url"
    TMD_RESOLVED_TITLE="${title:-$url}"
    return 0
}

# Populate TMD_PLAYLIST from tab-delimited yt-dlp search lines:
#   <webpage_url>\t<duration_string>\t<title>
media_load_yt_lines() {
    local raw_lines="$1"
    local query="$2"

    TMD_IN_YT_MODE=1
    TMD_YT_QUERY="$query"
    TMD_FILTER=""
    TMD_CURSOR_IDX=0
    TMD_SCROLL_OFFSET=0
    TMD_ACTIVE_IDX=-1

    TMD_PLAYLIST=("$TMD_CWD")
    TMD_PLAYLIST_TYPES=("back_local")
    TMD_PLAYLIST_LABELS=("Back to Local Files")

    local line url dur title label added=0
    while IFS=$'\t' read -r url dur title; do
        [[ -z "$url" ]] && continue
        if [[ -n "$dur" && "$dur" != "NA" ]]; then
            label="[$dur] ${title:-$url}"
        else
            label="${title:-$url}"
        fi
        TMD_PLAYLIST+=("$url")
        TMD_PLAYLIST_TYPES+=("yt")
        TMD_PLAYLIST_LABELS+=("$label")
        (( added++ ))
    done <<< "$raw_lines"

    media_apply_filter
    (( added > 0 ))
}

# Search YouTube via yt-dlp --flat-playlist and load results into sidebar
media_search_youtube() {
    local query="$1"
    local limit="${2:-12}"
    [[ -z "$query" ]] && return 1
    command -v yt-dlp >/dev/null 2>&1 || return 2

    local results
    results="$(yt-dlp --flat-playlist --no-warnings \
        --print $'%(webpage_url)s\t%(duration_string)s\t%(title)s' \
        "ytsearch${limit}:${query}" </dev/null 2>/dev/null || true)"
    [[ -z "$results" ]] && return 1

    media_load_yt_lines "$results" "$query"
}

# Append a URL item into the current playlist
media_add_url_item() {
    local url="$1"
    local label="${2:-$url}"
    TMD_PLAYLIST+=("$url")
    TMD_PLAYLIST_TYPES+=("stream")
    TMD_PLAYLIST_LABELS+=("$label")
    media_apply_filter
    local idx=$(( ${#TMD_PLAYLIST[@]} - 1 ))
    local v
    for (( v = 0; v < ${#TMD_VIEW_INDICES[@]}; v++ )); do
        if (( TMD_VIEW_INDICES[v] == idx )); then
            TMD_CURSOR_IDX="$v"
            break
        fi
    done
    printf '%d' "$idx"
}

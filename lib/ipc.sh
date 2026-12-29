#!/usr/bin/env bash
# mpv daemon lifecycle and pure-Bash JSON IPC client over UNIX socket.

[[ -n "${_TMD_IPC_LOADED:-}" ]] && return 0
readonly _TMD_IPC_LOADED=1

TMD_MPV_PID=""

# Escape a string for safe embedding inside a JSON double-quoted string
ipc_json_escape() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\t'/\\t}"
    s="${s//$'\r'/\\r}"
    s="${s//$'\n'/\\n}"
    printf '%s' "$s"
}

# Extract the value of "data" from a single-line mpv JSON IPC response.
# Prints the unquoted/raw value and returns 0, or returns 1 if missing/null.
ipc_json_extract_data() {
    local json="$1"
    local val=""

    # String value: "data":"..."
    if [[ "$json" =~ \"data\":\"(([^\"\\]|\\.)*)\" ]]; then
        val="${BASH_REMATCH[1]}"
        val="${val//\\\"/\"}"
        val="${val//\\\\/\\}"
        val="${val//\\n/$'\n'}"
        val="${val//\\t/$'\t'}"
        printf '%s' "$val"
        return 0
    fi

    # Primitive value: number, true, false, null
    if [[ "$json" =~ \"data\":(true|false|null|-?[0-9]+(\.[0-9]+)?) ]]; then
        val="${BASH_REMATCH[1]}"
        [[ "$val" == "null" ]] && return 1
        printf '%s' "$val"
        return 0
    fi

    return 1
}

ipc_json_is_ok() {
    local json="$1"
    [[ "$json" == *'"error":"success"'* ]]
}

ipc_start() {
    mkdir -p "$TMD_RUNTIME_DIR"
    rm -f "$TMD_IPC_SOCK"

    mpv --idle=yes \
        --no-video \
        --really-quiet \
        --no-terminal \
        --audio-display=no \
        --input-ipc-server="$TMD_IPC_SOCK" \
        --volume="$TMD_VOLUME" \
        --speed="$TMD_SPEED" \
        </dev/null >/dev/null 2>&1 &
    TMD_MPV_PID=$!

    local i
    for (( i = 0; i < 60; i++ )); do
        [[ -S "$TMD_IPC_SOCK" ]] && return 0
        sleep 0.05
    done

    tmd_log "ERROR" "Timed out waiting for mpv IPC socket: $TMD_IPC_SOCK"
    return 1
}

ipc_stop() {
    if [[ -n "$TMD_MPV_PID" ]] && kill -0 "$TMD_MPV_PID" 2>/dev/null; then
        ipc_send '{"command":["quit"],"request_id":99}' >/dev/null 2>&1 || true
        local i
        for (( i = 0; i < 10; i++ )); do
            kill -0 "$TMD_MPV_PID" 2>/dev/null || break
            sleep 0.02
        done
        kill -9 "$TMD_MPV_PID" 2>/dev/null || true
        wait "$TMD_MPV_PID" 2>/dev/null || true
    fi
    TMD_MPV_PID=""
    rm -f "$TMD_IPC_SOCK"
}

# Send a JSON IPC command line and output the matching response line.
ipc_send() {
    local payload="$1"
    local req_id="${2:-0}"
    [[ -S "$TMD_IPC_SOCK" ]] || return 1

    local reply line
    reply="$(printf '%s\n' "$payload" | socat -t 0.05 -T 0.05 - "UNIX-CONNECT:$TMD_IPC_SOCK" 2>/dev/null || true)"
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        # Ignore async mpv event broadcasts; match response object
        if [[ "$line" == *'"error":'* ]]; then
            if [[ "$req_id" == "0" || "$line" == *"\"request_id\":$req_id"* ]]; then
                printf '%s\n' "$line"
                ipc_json_is_ok "$line"
                return $?
            fi
        fi
    done <<< "$reply"
    return 1
}

ipc_get_prop() {
    local prop="$1"
    local escaped
    escaped="$(ipc_json_escape "$prop")"
    local resp
    resp="$(ipc_send "{\"command\":[\"get_property\",\"$escaped\"],\"request_id\":1}" 1)" || return 1
    ipc_json_extract_data "$resp"
}

ipc_set_prop_num() {
    local prop="$1"
    local val="$2"
    local escaped
    escaped="$(ipc_json_escape "$prop")"
    ipc_send "{\"command\":[\"set_property\",\"$escaped\",$val],\"request_id\":2}" 2 >/dev/null
}

ipc_set_prop_bool() {
    local prop="$1"
    local val="$2" # true | false
    local escaped
    escaped="$(ipc_json_escape "$prop")"
    ipc_send "{\"command\":[\"set_property\",\"$escaped\",$val],\"request_id\":2}" 2 >/dev/null
}

ipc_load() {
    local source="$1"
    local escaped
    escaped="$(ipc_json_escape "$source")"
    ipc_send "{\"command\":[\"loadfile\",\"$escaped\",\"replace\"],\"request_id\":10}" 10 >/dev/null
}

ipc_stop_playback() {
    ipc_send '{"command":["stop"],"request_id":11}' 11 >/dev/null
}

ipc_toggle_pause() {
    ipc_send '{"command":["cycle","pause"],"request_id":12}' 12 >/dev/null
}

ipc_seek_relative() {
    local delta="$1"
    ipc_send "{\"command\":[\"seek\",$delta,\"relative\"],\"request_id\":13}" 13 >/dev/null
}

ipc_set_volume() {
    local vol="$1"
    (( vol < 0 )) && vol=0
    (( vol > 130 )) && vol=130
    TMD_VOLUME="$vol"
    ipc_set_prop_num "volume" "$vol"
}

ipc_set_speed() {
    local spd="$1"
    TMD_SPEED="$spd"
    ipc_set_prop_num "speed" "$spd"
}

# Batch-query playback state in a single socat round-trip for low overhead.
# Updates: TMD_CUR_TIME_POS, TMD_CUR_DURATION, TMD_CUR_PAUSED, TMD_CUR_IDLE
TMD_CUR_IDLE="yes"
ipc_poll_state() {
    [[ -S "$TMD_IPC_SOCK" ]] || return 1

    local batch
    batch=$'{"command":["get_property","time-pos"],"request_id":1}\n'
    batch+=$'{"command":["get_property","duration"],"request_id":2}\n'
    batch+=$'{"command":["get_property","pause"],"request_id":3}\n'
    batch+=$'{"command":["get_property","idle-active"],"request_id":4}'

    local reply line val
    reply="$(printf '%s\n' "$batch" | socat -t 0.05 -T 0.05 - "UNIX-CONNECT:$TMD_IPC_SOCK" 2>/dev/null || true)"
    [[ -z "$reply" ]] && return 1

    while IFS= read -r line; do
        [[ "$line" != *'"error":'* ]] && continue
        if [[ "$line" == *'"request_id":1'* ]]; then
            if val="$(ipc_json_extract_data "$line")"; then
                TMD_CUR_TIME_POS="$val"
            fi
        elif [[ "$line" == *'"request_id":2'* ]]; then
            if val="$(ipc_json_extract_data "$line")"; then
                TMD_CUR_DURATION="$val"
            fi
        elif [[ "$line" == *'"request_id":3'* ]]; then
            if val="$(ipc_json_extract_data "$line")"; then
                if [[ "$val" == "true" ]]; then
                    TMD_CUR_PAUSED=1
                else
                    TMD_CUR_PAUSED=0
                fi
            fi
        elif [[ "$line" == *'"request_id":4'* ]]; then
            if val="$(ipc_json_extract_data "$line")"; then
                if [[ "$val" == "true" ]]; then
                    TMD_CUR_IDLE="yes"
                else
                    TMD_CUR_IDLE="no"
                fi
            fi
        fi
    done <<< "$reply"
    return 0
}

#!/usr/bin/env bash
# Structured debug logger for TMD.

[[ -n "${_TMD_LOG_LOADED:-}" ]] && return 0
readonly _TMD_LOG_LOADED=1

tmd_log_init() {
    mkdir -p "$TMD_RUNTIME_DIR"
    if [[ "$TMD_DEBUG" == "1" ]]; then
        : > "$TMD_LOG_FILE"
        tmd_log "INFO" "TMD v${TMD_VERSION} started (PID=$$)"
    fi
}

tmd_log() {
    [[ "$TMD_DEBUG" != "1" ]] && return 0
    local level="$1"
    shift
    local ts
    printf -v ts '%(%H:%M:%S)T' -1
    printf '[%s] [%s] %s\n' "$ts" "$level" "$*" >> "$TMD_LOG_FILE" 2>/dev/null || true
}

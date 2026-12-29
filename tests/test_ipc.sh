#!/usr/bin/env bash
# Unit & live mpv integration tests for lib/ipc.sh

# shellcheck source=lib/config.sh
source "$ROOT_DIR/lib/config.sh"
# shellcheck source=lib/log.sh
source "$ROOT_DIR/lib/log.sh"
# shellcheck source=lib/ipc.sh
source "$ROOT_DIR/lib/ipc.sh"

# 1. JSON escaping
assert_eq 'hello \"world\" \\ path' "$(ipc_json_escape 'hello "world" \ path')" "ipc_json_escape quotes and backslashes"

# 2. JSON data extraction
assert_eq "mpv v0.40.0" "$(ipc_json_extract_data '{"data":"mpv v0.40.0","request_id":0,"error":"success"}')" "extract string data"
assert_eq 'say "hi"' "$(ipc_json_extract_data '{"data":"say \"hi\"","request_id":1,"error":"success"}')" "extract escaped quotes inside string"
assert_eq "42.75" "$(ipc_json_extract_data '{"data":42.75,"request_id":1,"error":"success"}')" "extract float data"
assert_eq "-5" "$(ipc_json_extract_data '{"data":-5,"request_id":1,"error":"success"}')" "extract negative int data"
assert_eq "true" "$(ipc_json_extract_data '{"data":true,"request_id":3,"error":"success"}')" "extract boolean data"
assert_fail "reject null data" ipc_json_extract_data '{"data":null,"request_id":1,"error":"success"}'
assert_ok "ipc_json_is_ok recognizes success" ipc_json_is_ok '{"data":1,"error":"success"}'
assert_fail "ipc_json_is_ok rejects unavailable" ipc_json_is_ok '{"error":"property unavailable"}'

# 3. Live mpv UNIX socket integration
TMD_RUNTIME_DIR="/tmp/tmd-unit-ipc-$$"
TMD_IPC_SOCK="$TMD_RUNTIME_DIR/mpv.sock"

if command -v mpv >/dev/null 2>&1 && command -v socat >/dev/null 2>&1; then
    assert_ok "ipc_start boots background mpv IPC server" ipc_start
    ver="$(ipc_get_prop "mpv-version" || true)"
    if [[ "$ver" == mpv* ]]; then
        printf '  \033[32mPASS\033[0m live mpv-version queried (%s)\n' "$ver"
        (( PASS_COUNT++ ))
    else
        printf '  \033[31mFAIL\033[0m live mpv-version query returned [%s]\n' "$ver"
        (( FAIL_COUNT++ ))
    fi
    assert_ok "ipc_set_volume updates mpv volume" ipc_set_volume 65
    vol="$(ipc_get_prop "volume" || true)"
    assert_eq "65" "${vol%%.*}" "live mpv volume matches 65"
    assert_ok "ipc_poll_state queries batch properties" ipc_poll_state
    assert_eq "yes" "$TMD_CUR_IDLE" "idle mpv reports idle-active=yes"
    ipc_stop
    rm -rf "$TMD_RUNTIME_DIR"
fi

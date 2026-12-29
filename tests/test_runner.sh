#!/usr/bin/env bash
# Zero-dependency pure-Bash test runner for TMD.

set -u

TESTS_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd -P "$TESTS_DIR/.." && pwd)"
export ROOT_DIR

PASS_COUNT=0
FAIL_COUNT=0

assert_eq() {
    local expected="$1"
    local actual="$2"
    local msg="${3:-values should match}"
    if [[ "$expected" == "$actual" ]]; then
        printf '  \033[32mPASS\033[0m %s\n' "$msg"
        (( PASS_COUNT++ ))
    else
        printf '  \033[31mFAIL\033[0m %s\n       expected: [%s]\n       actual:   [%s]\n' "$msg" "$expected" "$actual"
        (( FAIL_COUNT++ ))
    fi
}

assert_ok() {
    local msg="$1"
    shift
    if "$@"; then
        printf '  \033[32mPASS\033[0m %s\n' "$msg"
        (( PASS_COUNT++ ))
    else
        printf '  \033[31mFAIL\033[0m %s (exit=%d)\n' "$msg" "$?"
        (( FAIL_COUNT++ ))
    fi
}

assert_fail() {
    local msg="$1"
    shift
    if ! "$@" >/dev/null 2>&1; then
        printf '  \033[32mPASS\033[0m %s\n' "$msg"
        (( PASS_COUNT++ ))
    else
        printf '  \033[31mFAIL\033[0m %s (expected non-zero exit)\n' "$msg"
        (( FAIL_COUNT++ ))
    fi
}

for tf in "$TESTS_DIR"/test_*.sh; do
    [[ "${tf##*/}" == "test_runner.sh" ]] && continue
    printf '\n\033[1;36m==> %s\033[0m\n' "${tf##*/}"
    # shellcheck disable=SC1090
    source "$tf"
done

printf '\n========================================\n'
printf 'Total: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
(( FAIL_COUNT == 0 ))

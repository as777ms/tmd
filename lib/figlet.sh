#!/usr/bin/env bash
# Pure-Bash 5-row Figlet-inspired ASCII banner renderer (zero external deps).

[[ -n "${_TMD_FIGLET_LOADED:-}" ]] && return 0
readonly _TMD_FIGLET_LOADED=1

# Populate associative lookup for 5-row Figlet-style uppercase glyphs
declare -gA TMD_FIGLET_GLYPHS=(
    # Letters A-Z (each glyph has 5 pipe-delimited rows of uniform width)
    ["A"]="  #  | # # |#####|#   #|#   #"
    ["B"]="#### |#   #|#### |#   #|#### "
    ["C"]=" ####|#    |#    |#    | ####"
    ["D"]="#### |#   #|#   #|#   #|#### "
    ["E"]="#####|#    |#### |#    |#####"
    ["F"]="#####|#    |#### |#    |#    "
    ["G"]=" ####|#    |#  ##|#   #| ####"
    ["H"]="#   #|#   #|#####|#   #|#   #"
    ["I"]="###| # | # | # |###"
    ["J"]="  ###|   # |   # |#  # | ##  "
    ["K"]="#   #|#  # |###  |#  # |#   #"
    ["L"]="#    |#    |#    |#    |#####"
    ["M"]="#   #|## ##|# # #|#   #|#   #"
    ["N"]="#   #|##  #|# # #|#  ##|#   #"
    ["O"]=" ### |#   #|#   #|#   #| ### "
    ["P"]="#### |#   #|#### |#    |#    "
    ["Q"]=" ### |#   #|# # #|#  # | ## #"
    ["R"]="#### |#   #|#### |#  # |#   #"
    ["S"]=" ####|#    | ### |    #|#### "
    ["T"]="#####|  #  |  #  |  #  |  #  "
    ["U"]="#   #|#   #|#   #|#   #| ### "
    ["V"]="#   #|#   #|#   #| # # |  #  "
    ["W"]="#   #|#   #|# # #|## ##|#   #"
    ["X"]="#   #| # # |  #  | # # |#   #"
    ["Y"]="#   #| # # |  #  |  #  |  #  "
    ["Z"]="#####|   # |  #  | #   |#####"
    # Digits 0-9
    ["0"]=" ### |#  ##|# # #|##  #| ### "
    ["1"]=" ##  |  #  |  #  |  #  | ### "
    ["2"]="#### |    #| ### |#    |#####"
    ["3"]="#### |    #| ### |    #|#### "
    ["4"]="#   #|#   #|#####|    #|    #"
    ["5"]="#####|#    |#### |    #|#### "
    ["6"]=" ####|#    |#### |#   #| ####"
    ["7"]="#####|   # |  #  | #   |#    "
    ["8"]=" ### |#   #| ### |#   #| ### "
    ["9"]=" ### |#   #| ####|    #|#### "
    # Punctuation & space
    [" "]="   |   |   |   |   "
    ["-"]="     |     |#####|     |     "
    ["_"]="     |     |     |     |#####"
    ["."]="   |   |   |   | # "
    [":"]="   | # |   | # |   "
    ["/"]="    #|   # |  #  | #   |#    "
    ["!"]=" # | # | # |   | # "
    ["?"]=" ### |#   #|  ## |     |  #  "
    ["+"]="     |  #  |#####|  #  |     "
    ["&"]=" ##  |#  # | ## #|#  # | ## #"
)

# Render text into 5 newline-separated rows constrained to max_width.
# Output is printed to stdout (5 lines).
figlet_render() {
    local text="$1"
    local max_width="${2:-80}"
    local upper="${text^^}"

    local -a rows=("" "" "" "" "")
    local len=${#upper}
    local i ch glyph r
    local cur_w=0

    for (( i = 0; i < len; i++ )); do
        ch="${upper:i:1}"
        glyph="${TMD_FIGLET_GLYPHS[$ch]:-${TMD_FIGLET_GLYPHS[" "]}}"

        local -a parts=()
        IFS='|' read -ra parts <<< "$glyph"
        local gw=${#parts[0]}
        local add_w=$(( gw + (cur_w > 0 ? 1 : 0) ))

        # Stop cleanly before exceeding viewport width
        if (( cur_w + add_w > max_width )); then
            break
        fi

        for (( r = 0; r < 5; r++ )); do
            if (( cur_w > 0 )); then
                rows[r]+=" "
            fi
            rows[r]+="${parts[r]}"
        done
        (( cur_w += add_w ))
    done

    printf '%s\n' "${rows[0]}" "${rows[1]}" "${rows[2]}" "${rows[3]}" "${rows[4]}"
}

# Draw centered 5-row Figlet banner inside a bounding box
figlet_draw_centered() {
    local start_row="$1"
    local start_col="$2"
    local box_w="$3"
    local text="$4"
    local color_seq="${5:-\033[1;36m}"

    local rendered
    rendered="$(figlet_render "$text" "$box_w")"

    local r=0 line pad_left col
    while IFS= read -r line; do
        local l_len=${#line}
        pad_left=$(( (box_w - l_len) / 2 ))
        (( pad_left < 0 )) && pad_left=0
        col=$(( start_col + pad_left ))
        printf '\033[%d;%dH%b%s\033[0m' "$((start_row + r))" "$col" "$color_seq" "$line"
        (( r++ ))
    done <<< "$rendered"
}

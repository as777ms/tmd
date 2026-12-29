#!/usr/bin/env bash
# Unit & pipeline tests for AWK Braille/ASCII rendering engine (lib/render.awk)

AWK_SCRIPT="$ROOT_DIR/lib/render.awk"

# Test 1: Braille bitmask 0x01 (top-left dot only -> U+2801 ⠁)
row0="255 255 255  0 0 0"
row_blank="0 0 0  0 0 0"
out_tl="$(printf '%s\n%s\n%s\n%s\n' "$row0" "$row_blank" "$row_blank" "$row_blank" \
    | LC_ALL=C awk -v mode=braille_mono -v width=1 -v height=1 -v origin_row=1 -v origin_col=1 -f "$AWK_SCRIPT")"
assert_eq $'\033[?2026h\033[1;1H⠁\033[0m\033[?2026l' "$out_tl" "Braille top-left pixel produces U+2801 (⠁)"

# Test 2: Braille bitmask 0x08 (top-right dot only -> U+2808 ⠈)
row0_tr="0 0 0  255 255 255"
out_tr="$(printf '%s\n%s\n%s\n%s\n' "$row0_tr" "$row_blank" "$row_blank" "$row_blank" \
    | LC_ALL=C awk -v mode=braille_mono -v width=1 -v height=1 -v origin_row=1 -v origin_col=1 -f "$AWK_SCRIPT")"
assert_eq $'\033[?2026h\033[1;1H⠈\033[0m\033[?2026l' "$out_tr" "Braille top-right pixel produces U+2808 (⠈)"

# Test 3: Braille all 8 dots on -> U+28FF (⣿) with 24-bit RGB escape
row_full="200 100 50  200 100 50"
out_full="$(printf '%s\n%s\n%s\n%s\n' "$row_full" "$row_full" "$row_full" "$row_full" \
    | LC_ALL=C awk -v mode=braille_color -v width=1 -v height=1 -v origin_row=2 -v origin_col=5 -f "$AWK_SCRIPT")"
assert_eq $'\033[?2026h\033[2;5H\033[38;2;200;100;50m⣿\033[0m\033[?2026l' "$out_full" "Braille full flat color produces 24-bit RGB U+28FF (⣿)"

# Test 4: ASCII monochrome dark vs bright
out_ascii="$(printf '0 0 0  255 255 255\n' \
    | LC_ALL=C awk -v mode=ascii_mono -v width=2 -v height=1 -v origin_row=1 -v origin_col=1 -f "$AWK_SCRIPT")"
assert_eq $'\033[?2026h\033[1;1H #\033[0m\033[?2026l' "$out_ascii" "ASCII mono maps black->space and white->#"

# Test 5: End-to-end synthetic ffmpeg -> od -> render.awk pipeline (10 frames)
if command -v ffmpeg >/dev/null 2>&1 && command -v stdbuf >/dev/null 2>&1; then
    frame_cnt="$(ffmpeg -hide_banner -loglevel error -f lavfi -i testsrc=duration=0.5:size=160x120:rate=20 \
        -vf "scale=40:32:flags=fast_bilinear" -f rawvideo -pix_fmt rgb24 - \
        | stdbuf -oL od -An -tu1 -w120 -v \
        | LC_ALL=C awk -v mode=braille_color -v width=20 -v height=8 -v origin_row=1 -v origin_col=1 -f "$AWK_SCRIPT" \
        | wc -l)"
    assert_eq "10" "$frame_cnt" "End-to-end ffmpeg->od->render.awk produces exact 10 frames"
fi

# High-speed AWK Pixel-to-ANSI Engine for TMD.
# Supports: braille_color, braille_mono, ascii_color, ascii_mono
# Input: decimal RGB24 byte rows from `od -An -tu1 -w<PW*3> -v`
# Output: one complete DEC-2026 synchronized ANSI frame per line, terminated by \n.

BEGIN {
    if (mode == "") mode = "braille_color"
    if (width == "" || width < 1) width = 80
    if (height == "" || height < 1) height = 24
    if (origin_row == "" || origin_row < 1) origin_row = 1
    if (origin_col == "" || origin_col < 1) origin_col = 1

    is_braille = (mode == "braille_color" || mode == "braille_mono") ? 1 : 0
    use_color  = (mode == "braille_color" || mode == "ascii_color") ? 1 : 0

    # Precompute 256 UTF-8 3-byte strings for U+2800..U+28FF (requires LC_ALL=C)
    for (m = 0; m < 256; m++) {
        cp = 10240 + m
        utf_b1 = 224 + int(cp / 4096)
        utf_b2 = 128 + (int(cp / 64) % 64)
        utf_b3 = 128 + (cp % 64)
        braille[m] = sprintf("%c%c%c", utf_b1, utf_b2, utf_b3)
    }

    # 16-level ASCII luminance ramp (dark -> bright)
    ramp = " .,:;i1tfLCG08@#"
    ramp_len = length(ramp)

    py = 0
    ty = 0
    frame_buf = ""
}

function emit_braille_row(term_row,    cx, x0, x1, y0a, y0b, y1a, y1b, y2a, y2b, y3a, y3b, min_y, max_y, avg_y, thresh, mask, on_cnt, on_r, on_g, on_b, fr, fg, fb, row_str, prev_r, prev_g, prev_b, dr, dg, db) {
    row_str = sprintf("\033[%d;%dH", term_row, origin_col)
    prev_r = -1; prev_g = -1; prev_b = -1

    for (cx = 0; cx < width; cx++) {
        x0 = cx * 2
        x1 = x0 + 1

        y0a = lum0[x0]; y0b = lum0[x1]
        y1a = lum1[x0]; y1b = lum1[x1]
        y2a = lum2[x0]; y2b = lum2[x1]
        y3a = lum3[x0]; y3b = lum3[x1]

        min_y = y0a; max_y = y0a
        if (y0b < min_y) min_y = y0b; if (y0b > max_y) max_y = y0b
        if (y1a < min_y) min_y = y1a; if (y1a > max_y) max_y = y1a
        if (y1b < min_y) min_y = y1b; if (y1b > max_y) max_y = y1b
        if (y2a < min_y) min_y = y2a; if (y2a > max_y) max_y = y2a
        if (y2b < min_y) min_y = y2b; if (y2b > max_y) max_y = y2b
        if (y3a < min_y) min_y = y3a; if (y3a > max_y) max_y = y3a
        if (y3b < min_y) min_y = y3b; if (y3b > max_y) max_y = y3b

        if (max_y < 14) {
            row_str = row_str " "
            continue
        }

        if ((max_y - min_y) <= 18) {
            avg_y = (y0a + y0b + y1a + y1b + y2a + y2b + y3a + y3b) * 0.125
            if (avg_y >= 42) mask = 255
            else if (avg_y >= 20) mask = 85
            else mask = 0

            if (mask == 0) {
                row_str = row_str " "
                continue
            }
            if (use_color) {
                fr = int((r0[x0] + r0[x1] + r1[x0] + r1[x1] + r2[x0] + r2[x1] + r3[x0] + r3[x1]) * 0.125)
                fg = int((g0[x0] + g0[x1] + g1[x0] + g1[x1] + g2[x0] + g2[x1] + g3[x0] + g3[x1]) * 0.125)
                fb = int((b0[x0] + b0[x1] + b1[x0] + b1[x1] + b2[x0] + b2[x1] + b3[x0] + b3[x1]) * 0.125)
            }
        } else {
            thresh = (min_y + max_y) * 0.5
            if (thresh < 18) thresh = 18
            mask = 0; on_cnt = 0; on_r = 0; on_g = 0; on_b = 0

            if (y0a >= thresh) { mask += 1;   if (use_color) { on_r += r0[x0]; on_g += g0[x0]; on_b += b0[x0]; on_cnt++ } }
            if (y1a >= thresh) { mask += 2;   if (use_color) { on_r += r1[x0]; on_g += g1[x0]; on_b += b1[x0]; on_cnt++ } }
            if (y2a >= thresh) { mask += 4;   if (use_color) { on_r += r2[x0]; on_g += g2[x0]; on_b += b2[x0]; on_cnt++ } }
            if (y0b >= thresh) { mask += 8;   if (use_color) { on_r += r0[x1]; on_g += g0[x1]; on_b += b0[x1]; on_cnt++ } }
            if (y1b >= thresh) { mask += 16;  if (use_color) { on_r += r1[x1]; on_g += g1[x1]; on_b += b1[x1]; on_cnt++ } }
            if (y2b >= thresh) { mask += 32;  if (use_color) { on_r += r2[x1]; on_g += g2[x1]; on_b += b2[x1]; on_cnt++ } }
            if (y3a >= thresh) { mask += 64;  if (use_color) { on_r += r3[x0]; on_g += g3[x0]; on_b += b3[x0]; on_cnt++ } }
            if (y3b >= thresh) { mask += 128; if (use_color) { on_r += r3[x1]; on_g += g3[x1]; on_b += b3[x1]; on_cnt++ } }

            if (mask == 0) {
                row_str = row_str " "
                continue
            }
            if (use_color) {
                fr = int(on_r / on_cnt)
                fg = int(on_g / on_cnt)
                fb = int(on_b / on_cnt)
            }
        }

        if (use_color) {
            dr = (fr >= prev_r) ? (fr - prev_r) : (prev_r - fr)
            dg = (fg >= prev_g) ? (fg - prev_g) : (prev_g - fg)
            db = (fb >= prev_b) ? (fb - prev_b) : (prev_b - fb)
            if (prev_r < 0 || dr > 10 || dg > 10 || db > 10) {
                row_str = row_str sprintf("\033[38;2;%d;%d;%dm", fr, fg, fb)
                prev_r = fr; prev_g = fg; prev_b = fb
            }
        }
        row_str = row_str braille[mask]
    }
    return row_str "\033[0m"
}

function emit_ascii_row(term_row,    cx, base, r, g, b, lum, idx, ch, row_str, prev_r, prev_g, prev_b, dr, dg, db) {
    row_str = sprintf("\033[%d;%dH", term_row, origin_col)
    prev_r = -1; prev_g = -1; prev_b = -1

    for (cx = 0; cx < width; cx++) {
        base = cx * 3
        r = $(base + 1) + 0
        g = $(base + 2) + 0
        b = $(base + 3) + 0
        lum = int((77 * r + 150 * g + 29 * b) / 256)
        idx = int((lum * (ramp_len - 1)) / 255) + 1
        if (idx < 1) idx = 1
        if (idx > ramp_len) idx = ramp_len
        ch = substr(ramp, idx, 1)

        if (ch == " ") {
            row_str = row_str " "
            continue
        }

        if (use_color) {
            dr = (r >= prev_r) ? (r - prev_r) : (prev_r - r)
            dg = (g >= prev_g) ? (g - prev_g) : (prev_g - g)
            db = (b >= prev_b) ? (b - prev_b) : (prev_b - b)
            if (prev_r < 0 || dr > 10 || dg > 10 || db > 10) {
                row_str = row_str sprintf("\033[38;2;%d;%d;%dm", r, g, b)
                prev_r = r; prev_g = g; prev_b = b
            }
        }
        row_str = row_str ch
    }
    return row_str "\033[0m"
}

{
    if (NF < width * 3) next

    if (is_braille) {
        pw = width * 2
        if (NF < pw * 3) next
        if (py == 0) {
            for (px = 0; px < pw; px++) {
                base = px * 3; rr = $(base + 1) + 0; gg = $(base + 2) + 0; bb = $(base + 3) + 0
                r0[px] = rr; g0[px] = gg; b0[px] = bb
                lum0[px] = int((77 * rr + 150 * gg + 29 * bb) / 256)
            }
        } else if (py == 1) {
            for (px = 0; px < pw; px++) {
                base = px * 3; rr = $(base + 1) + 0; gg = $(base + 2) + 0; bb = $(base + 3) + 0
                r1[px] = rr; g1[px] = gg; b1[px] = bb
                lum1[px] = int((77 * rr + 150 * gg + 29 * bb) / 256)
            }
        } else if (py == 2) {
            for (px = 0; px < pw; px++) {
                base = px * 3; rr = $(base + 1) + 0; gg = $(base + 2) + 0; bb = $(base + 3) + 0
                r2[px] = rr; g2[px] = gg; b2[px] = bb
                lum2[px] = int((77 * rr + 150 * gg + 29 * bb) / 256)
            }
        } else {
            for (px = 0; px < pw; px++) {
                base = px * 3; rr = $(base + 1) + 0; gg = $(base + 2) + 0; bb = $(base + 3) + 0
                r3[px] = rr; g3[px] = gg; b3[px] = bb
                lum3[px] = int((77 * rr + 150 * gg + 29 * bb) / 256)
            }
        }
        py++
        if (py == 4) {
            frame_buf = frame_buf emit_braille_row(origin_row + ty)
            py = 0
            ty++
            if (ty == height) {
                printf "\033[?2026h%s\033[?2026l\n", frame_buf
                fflush()
                frame_buf = ""
                ty = 0
            }
        }
    } else {
        frame_buf = frame_buf emit_ascii_row(origin_row + ty)
        ty++
        if (ty == height) {
            printf "\033[?2026h%s\033[?2026l\n", frame_buf
            fflush()
            frame_buf = ""
            ty = 0
        }
    }
}

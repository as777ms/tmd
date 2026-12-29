#!/usr/bin/env bash
# Unit tests for lib/media.sh and bin/tmd CLI flags

# shellcheck source=lib/config.sh
source "$ROOT_DIR/lib/config.sh"
# shellcheck source=lib/media.sh
source "$ROOT_DIR/lib/media.sh"

# 1. Extension classification
assert_eq "video" "$(media_classify_ext "movie.MKV")" "classifies .MKV as video"
assert_eq "audio" "$(media_classify_ext "/tmp/song.flac")" "classifies .flac as audio"
assert_eq "" "$(media_classify_ext "notes.txt")" "ignores non-media .txt"

# 2. URL detection
assert_ok "detects https URL" media_is_url "https://www.youtube.com/watch?v=dQw4w9WgXcQ"
assert_fail "rejects local path as URL" media_is_url "/home/user/video.mp4"

# 3. Time formatting & ms conversion
assert_eq "00:00" "$(media_format_time 0)" "formats 0s"
assert_eq "01:05" "$(media_format_time 65.8)" "formats 65.8s"
assert_eq "01:01:05" "$(media_format_time 3665)" "formats 3665s"
assert_eq "12340" "$(media_time_to_ms "12.34")" "converts 12.34s to 12340ms"
assert_eq "8089" "$(media_time_to_ms "8.089")" "converts 8.089s to 8089ms without octal bug"

# 4. Directory scan & live filtering
tmp_media="/tmp/tmd-unit-media-$$"
mkdir -p "$tmp_media/sub_album"
touch "$tmp_media/alpha_clip.mp4" "$tmp_media/beta_track.mp3" "$tmp_media/ignore.md"

assert_ok "media_scan_dir succeeds" media_scan_dir "$tmp_media"
assert_eq "4" "${#TMD_PLAYLIST[@]}" "scans parent + dir + 2 media files (ignores .md)"

TMD_FILTER="beta"
media_apply_filter
assert_eq "1" "${#TMD_VIEW_INDICES[@]}" "filter 'beta' narrows playlist to 1 match"
TMD_FILTER=""
media_apply_filter
rm -rf "$tmp_media"

# 4b. YouTube search result parsing & labeling
yt_sample=$'https://www.youtube.com/watch?v=abc123\t03:45\tLofi Study Beats\nhttps://www.youtube.com/watch?v=xyz789\t12:10\tLinux Terminal Jazz'
assert_ok "media_load_yt_lines parses search rows" media_load_yt_lines "$yt_sample" "lofi"
assert_eq "1" "$TMD_IN_YT_MODE" "sets TMD_IN_YT_MODE=1"
assert_eq "3" "${#TMD_PLAYLIST[@]}" "populates back_local + 2 YouTube results"
assert_eq "yt" "${TMD_PLAYLIST_TYPES[1]}" "marks item as yt type"
assert_eq "[03:45] Lofi Study Beats" "${TMD_PLAYLIST_LABELS[1]}" "formats duration + title label"
TMD_FILTER="jazz"
media_apply_filter
assert_eq "1" "${#TMD_VIEW_INDICES[@]}" "filter matches YouTube title label"
TMD_FILTER=""

# 5. CLI flag tests
assert_ok "bin/tmd --help exits 0" "$ROOT_DIR/bin/tmd" --help
assert_eq "tmd 1.0.0" "$("$ROOT_DIR/bin/tmd" --version)" "bin/tmd --version prints version"
assert_fail "bin/tmd rejects invalid --mode" "$ROOT_DIR/bin/tmd" --mode invalid_xyz
assert_fail "bin/tmd rejects invalid --fps" "$ROOT_DIR/bin/tmd" --fps 999

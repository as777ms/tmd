# tmd (Terminal Media Dashboard)

A terminal media player and dashboard built in Bash and AWK. It plays local audio/video and streams YouTube right inside your terminal using `mpv` for audio, `ffmpeg` for decoding, and a custom Unicode Braille / ASCII renderer for video.

![TMD playing a YouTube video in 24-bit Unicode Braille mode](tcp_pro.png)

---

## Why I Built This

Most CLI video scripts either wrap an external renderer like `chafa` or `jp2a`, or let `mpv` hijack the whole terminal so you lose your file browser and controls. I wanted a single-keypress TUI dashboard written from scratch in Bash where you can search YouTube, browse local folders, switch render styles on the fly, and keep audio + video cleanly synced without Python, Node, or C dependencies.

### Highlights

- **5 display modes** (`m`): 24-bit TrueColor Braille, monochrome Braille, 24-bit color ASCII, monochrome ASCII, and an audio-only Figlet banner + spectrum view (`v` or `Esc` to hide video pixels while audio keeps playing).
- **YouTube search & URL streaming** (`y` / `u`): Built-in search bar using `yt-dlp`, supporting both muxed streams and split video/audio playback.
- **Custom 2×4 Braille engine** ([`lib/render.awk`](lib/render.awk)): Maps each 2×4 pixel block to `U+2800`–`U+28FF` with adaptive contrast thresholding, RGB color compression, and DEC-2026 synchronized frame updates so playback doesn't flicker.
- **Audio-video sync via `mpv` IPC** ([`lib/ipc.sh`](lib/ipc.sh), [`lib/render.sh`](lib/render.sh)): Talks to a headless `mpv` instance over a UNIX socket (`socat`), tracks `time-pos` drift in pure Bash integer math, and skips lagging frames or seeks `ffmpeg` cleanly.
- **Responsive controls & safe cleanup**: Resizable sidebar (`w` / `b`), live filtering (`/`), quality presets (`Q`: `LITE` 56×18, `NORMAL` 72×22, `HIGH`), `SIGWINCH` resize support, and clean terminal restore on `q` or `Ctrl+C`.

---

## Quick Start

### Dependencies

**Arch Linux**
```bash
sudo pacman -S bash mpv ffmpeg socat gawk coreutils yt-dlp
```

**Debian / Ubuntu / Parrot**
```bash
sudo apt install bash mpv ffmpeg socat gawk coreutils
```
If your distro's `yt-dlp` is outdated and YouTube rejects streams (`The page needs to be reloaded`), grab the latest `yt-dlp` release binary:
```bash
sudo curl -L https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp -o /usr/local/bin/yt-dlp
sudo chmod a+rx /usr/local/bin/yt-dlp
```

### Install & Run

```bash
git clone https://github.com/as777ms/tmd.git
cd tmd
./bin/tmd
```

Install system-wide:
```bash
sudo make install
tmd
```

Or build the Arch package locally from [`packaging/PKGBUILD`](packaging/PKGBUILD):
```bash
cd packaging && makepkg -si
```

### Usage Examples

```bash
tmd                                  # Open dashboard in current directory
tmd ~/Videos                         # Browse a specific folder
tmd movie.mp4                        # Play a local video immediately
tmd -m ascii -q lite clip.mp4        # Lightweight color ASCII mode
tmd "https://youtu.be/dQw4w9WgXcQ"   # Stream a YouTube URL directly
```

---

## Keybindings

| Key | Action | Key | Action |
| :--- | :--- | :--- | :--- |
| `y` | Search YouTube | `Enter` | Open folder / play item |
| `u` | Stream direct URL | `Space` | Play / pause |
| `↑` / `↓` (`j`/`k`) | Move cursor | `←` / `→` | Seek -5s / +5s |
| `PgUp` / `PgDn` | Jump 10 items | `[` / `]` | Seek -30s / +30s |
| `n` / `p` | Next / previous track | `+` / `-` | Volume up / down |
| `m` | Cycle display mode | `<` / `>` | Speed -0.25x / +0.25x |
| `v` / `Esc` | Hide video pixels (audio stays on) | `b` / `Tab` | Toggle sidebar |
| `w` | Cycle sidebar width | `Q` | Cycle quality (`LITE` / `NORM` / `HIGH`) |
| `/` | Filter current list | `L` | Back to local files |
| `?` | Help overlay | `s` / `q` / `Ctrl+C` | Stop / quit |

---

## Architecture Overview

```text
bin/tmd (Event Loop: read -rsn1, SIGWINCH, A/V clock sync)
  ├── lib/ipc.sh ──(socat UNIX socket)──> mpv --no-video (audio + master clock)
  └── lib/render.sh ──> ffmpeg | stdbuf -oL od | render.awk ──> FIFO ──> TUI
```

- [`bin/tmd`](bin/tmd) — CLI flags, single-keypress loop, playback state, signal/exit traps.
- [`lib/ipc.sh`](lib/ipc.sh) — `mpv` daemon lifecycle, batched socket queries, pure-Bash JSON parser.
- [`lib/render.awk`](lib/render.awk) — Flat-array 2×4 Braille & ASCII renderer with 24-bit color RLE.
- [`lib/render.sh`](lib/render.sh) — Frame FIFO reader, drift math, adaptive FPS fallback, audio spectrum.
- [`lib/figlet.sh`](lib/figlet.sh) — Pure-Bash 5-row banner font for audio-only and welcome screens.
- [`lib/media.sh`](lib/media.sh) — Directory scanner, `ffprobe` metadata reader, `yt-dlp` search/resolver.
- [`lib/tui.sh`](lib/tui.sh) & [`lib/terminal.sh`](lib/terminal.sh) — Split-pane layout, raw `Esc`-aware input, `stty` lifecycle.

---

## Tests & Linting

```bash
make test    # 56 unit & integration checks (IPC, Braille bitmasks, Figlet, layout, CLI)
make lint    # ShellCheck static analysis
```

## Roadmap

- Publish `tmd` to AUR (`yay -S tmd`)
- PowerShell 7+ port for Windows Terminal using `mpv` named pipes (`\\.\pipe\tmd-mpv`)

## License

[MIT](LICENSE)

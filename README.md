# Kagewerk Music

![Demo](demo.gif)

**A music panel for Hyprland.** Press a key, type a song, and it plays, with lyrics that follow along.

It plays your own files and music from YouTube Music, in one place.

## What it does

- Search songs, artists, albums and playlists, or paste a Spotify or YouTube link
- Lyrics that move with the song, from [LRCLIB](https://lrclib.net)
- Favourites, your own playlists, similar songs, radio, and a queue
- Sound settings, speed, sleep timer
- Save a song to `~/Music/Downloaded`
- Keeps playing when the panel closes or restarts, because the player ([mpv](https://mpv.io)) runs on its own

It finds your own songs in `~/Music`, `~/Downloads/YouTube` and `~/Downloads/Spotify`.

## Install

You need Hyprland (or another Wayland desktop with layer-shell) and [Quickshell](https://quickshell.org). Made on Arch Linux.

```bash
git clone https://github.com/aryanmaurya397/kagewerk-music
cd kagewerk-music
./install.sh --dry-run   # shows every step, changes nothing
./install.sh
systemctl --user start kagewerk-music
```

It uses the font [Space Grotesk](https://fonts.google.com/specimen/Space+Grotesk) if you have it.

## Keys

Add one to your Hyprland config:

```lua
hl.bind("SUPER + Y", hl.dsp.exec_cmd("qs -c kagewerk-music ipc call music toggle"))
```

Also there: `music playpause`, `music next`, `music prev`. Normal media keys work too, through `playerctl` and `mpv-mpris`. `Esc` closes the panel.

## How it works

```
panel (QML)  <- JSON lines ->  music.py  ->  mpv
                                  |-- ytmusicapi: search, artists, playlists
                                  |-- yt-dlp: finds the audio
                                  '-- LRCLIB: lyrics
```

- `shell/` is the panel. `backend/music.py` does the work and starts the first time you open it.
- Your library is one file on your computer: `~/.local/share/minima-music/library.json`.
- Change colours and fonts in `shell/Theme.qml`.

## Good to know

- **It is unofficial.** It reads YouTube Music in ways YouTube does not offer or support. That is against YouTube's terms, and it can break any day. If it does, run `./install.sh` again to update the helpers.
- Only save music you have the right to save.
- A Spotify link is used to read the song names; the sound comes from YouTube Music.
- Not made by, or connected to, YouTube, Google or Spotify. The layout is inspired by Spotify.
- If you already use the full Kagewerk desktop, you have this panel. Do not install both.

## The Kagewerk family

*Kage* (影) is Japanese for shadow, *Werk* is German for craft: small details you only notice when they move.

- [kagewerk](https://github.com/aryanmaurya397/kagewerk): the whole desktop
- [kagewerk-pal](https://github.com/aryanmaurya397/kagewerk-pal): the desktop girl
- [kagewerk-music](https://github.com/aryanmaurya397/kagewerk-music): the music panel
- [kagewerk-download](https://github.com/aryanmaurya397/kagewerk-download): the `download` command

## Credits and licence

[Quickshell](https://quickshell.org), [mpv](https://mpv.io), [yt-dlp](https://github.com/yt-dlp/yt-dlp), [ytmusicapi](https://github.com/sigma67/ytmusicapi), [LRCLIB](https://lrclib.net). My own code is under the [MIT licence](LICENSE).

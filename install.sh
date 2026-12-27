#!/usr/bin/env bash
# Kagewerk Music installer. Look first:  ./install.sh --dry-run
#   --dry-run   print every step, change nothing
#   --no-pkgs   do not install packages (pacman)
#   --no-venv   skip the Python environment
# Files it would replace are first copied to ~/.local/share/kagewerk-music/backup-<time>/
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dry=0 pkgs=1 venv=1
for a in "$@"; do
  case "$a" in
    --dry-run) dry=1 ;; --no-pkgs) pkgs=0 ;; --no-venv) venv=0 ;;
    -h|--help) grep '^# ' "$0" | head -5 | cut -c3-; exit 0 ;;
    *) echo "Unknown option: $a (try --help)" >&2; exit 2 ;;
  esac
done
[[ $EUID -ne 0 ]] || { echo "Run this as your normal user, not root." >&2; exit 1; }

backup="$HOME/.local/share/kagewerk-music/backup-$(date +%Y%m%d-%H%M%S)"
say() { printf '\033[1m==>\033[0m %s\n' "$*"; }
run() { if (( dry )); then printf '   would run:'; printf ' %q' "$@"; echo; else "$@"; fi; }
keep() {   # back up a file that is about to change
  local b="$backup/${1#"$HOME"/}"
  [[ -e "$1" ]] || return 0
  run mkdir -p "$(dirname "$b")"; run cp -a "$1" "$b"
}
put() {    # put <from repo> <to>
  if [[ -f "$2" ]] && cmp -s "$here/$1" "$2"; then return 0; fi
  keep "$2"; run mkdir -p "$(dirname "$2")"; run cp -a --remove-destination "$here/$1" "$2"
}
need() {
  (( pkgs )) || return 0
  if command -v pacman >/dev/null; then say "Packages"; run sudo pacman -S --needed "$@"
  else say "No pacman here. Install these with your own package manager:"; echo "   $*"; fi
}
mkvenv() {  # mkvenv <folder> <packages...>
  local v="$1"; shift
  if command -v uv >/dev/null; then
    [[ -x "$v/bin/python" ]] || run uv venv "$v"
    run uv pip install --python "$v/bin/python" -U "$@"
  else
    [[ -x "$v/bin/python" ]] || run python3 -m venv "$v"
    run "$v/bin/python" -m pip install -U "$@"
  fi
}

need quickshell mpv mpv-mpris yt-dlp ffmpeg python uv wl-clipboard ttf-jetbrains-mono-nerd
say "Files"
for f in "$here"/shell/*; do put "shell/${f##*/}" "$HOME/.config/quickshell/kagewerk-music/${f##*/}"; done
put backend/music.py "$HOME/.local/share/minima-music/music.py"
put systemd/kagewerk-music.service "$HOME/.config/systemd/user/kagewerk-music.service"
if (( venv )); then
  say "Python environment"
  mkvenv "$HOME/.local/share/minima-music/venv" ytmusicapi yt-dlp mutagen
fi
run systemctl --user daemon-reload
run systemctl --user enable kagewerk-music.service

echo
if (( dry )); then echo "Dry run only: nothing was changed."; exit 0; fi
[[ -d "$backup" ]] && echo "Your old files: $backup"
echo "Done. Start it now:   systemctl --user start kagewerk-music"
echo "Open it:              qs -c kagewerk-music ipc call music toggle"

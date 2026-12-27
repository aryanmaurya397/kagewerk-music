"""Backend of the Minima music panel. JSON lines in on stdin, JSON lines out on stdout.

Songs: own files first, then YouTube Music (ytmusicapi finds, yt-dlp gives the plain audio stream,
so no ads). Lyrics: the file itself, LRCLIB, then YouTube Music. Sound: one mpv in its own systemd
unit, so it survives a restart of the shell. mpv's playlist is the truth about what plays.
"""
import hashlib, json, os, random, re, socket, subprocess, sys, threading, time, unicodedata
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HOME = Path.home()
RUN = Path(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}"))
SOCK = os.environ.get("MINIMA_MUSIC_SOCK", str(RUN / "minima-music.sock"))
UNIT = os.environ.get("MINIMA_MUSIC_UNIT", "minima-music")
STATE = Path(SOCK + ".json")
CACHE = HOME / ".cache/minima"
FOLDERS = [HOME / "Music", HOME / "Downloads/YouTube", HOME / "Downloads/Spotify"]
AUDIO = {".mp3", ".m4a", ".opus", ".flac", ".ogg", ".wav"}
OFFLINE = os.environ.get("MINIMA_MUSIC_OFFLINE") == "1"     # for tests

out_lock = threading.Lock()


def emit(ev, **data):
    with out_lock:
        print(json.dumps({"ev": ev, **data}, ensure_ascii=False), flush=True)


def log(*a):
    print(*a, file=sys.stderr, flush=True)


def norm(text):
    text = unicodedata.normalize("NFKD", text.casefold())
    text = "".join(c for c in text if unicodedata.category(c) != "Mn")
    return re.findall(r"\w+", re.sub(r"['’`]", "", text))


# ---------------------------------------------------------------- own files

class Library:
    def __init__(self):
        self.songs, self.stamp = [], 0
        self.lock = threading.Lock()

    def scan(self):
        with self.lock:
            if time.time() - self.stamp < 60:
                return self.songs
            known = {s["id"]: s for s in self.songs}
            songs = []
            for folder in FOLDERS:
                for p in sorted(folder.rglob("*")) if folder.is_dir() else []:
                    if p.suffix.lower() in AUDIO and p.is_file():
                        songs.append(known.get(f"file:{p}") or self.read(p))
            self.songs, self.stamp = songs, time.time()
            return songs

    @staticmethod
    def read(p):
        title, artist, album, secs = "", "", "", 0
        try:
            import mutagen
            f = mutagen.File(p, easy=True)
            if f is not None:
                secs = f.info.length
                tag = lambda k: (f.get(k) or [""])[0] if f.tags else ""
                title, artist, album = tag("title"), tag("artist"), tag("album")
        except Exception as e:
            log("tags", p, e)
        if not title:
            title = re.sub(r"^\d+\s*[-.]\s*", "", p.stem)
            title = re.sub(r"\s*\[[\w-]{11}\]( \d+kbps)?$", "", title)
        return {"id": f"file:{p}", "title": title, "artist": artist, "album": album,
                "secs": round(secs), "art": "", "src": "file"}

    def find(self, q):
        want = norm(q)
        hits = []
        for s in self.scan():
            title, rest = norm(s["title"]), norm(s["artist"] + " " + s["album"])
            if want and all(any(w.startswith(x) for w in title + rest) for x in want):
                hits.append((0 if " ".join(title).startswith(" ".join(want)) else 1, s["title"], s))
        return [h[2] for h in sorted(hits, key=lambda h: h[:2])]


def file_art(path):
    """Cover picture inside a file, saved to the cache once."""
    dest = CACHE / "covers" / (hashlib.sha1(path.encode()).hexdigest() + ".img")
    if not dest.exists():
        data = b""
        try:
            import mutagen
            f = mutagen.File(path)
            if getattr(f, "pictures", None):
                data = f.pictures[0].data
            elif f is not None and f.tags:
                if "covr" in f.tags:
                    data = bytes(f.tags["covr"][0])
                elif "metadata_block_picture" in f.tags:
                    import base64
                    from mutagen.flac import Picture
                    data = Picture(base64.b64decode(f.tags["metadata_block_picture"][0])).data
                elif hasattr(f.tags, "getall") and f.tags.getall("APIC"):
                    data = f.tags.getall("APIC")[0].data
        except Exception as e:
            log("cover", path, e)
        if not data:
            return ""
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(data)
    return dest.as_uri()


# ---------------------------------------------------------------- YouTube Music

def walk(o, key):
    if isinstance(o, dict):
        for k, v in o.items():
            if k == key:
                yield v
            else:
                yield from walk(v, key)
    elif isinstance(o, list):
        for x in o:
            yield from walk(x, key)


def seconds(text):
    try:
        n = 0
        for part in text.split(":"):
            n = n * 60 + int(part)
        return n
    except (ValueError, AttributeError):
        return 0


def yt_row(t):
    vid = t.get("videoId")
    if not vid or not t.get("title"):
        return None
    thumbs = t.get("thumbnails") or t.get("thumbnail") or []
    if isinstance(thumbs, dict):
        thumbs = thumbs.get("thumbnails") or []
    art = thumbs[-1]["url"] if thumbs else ""
    album = t.get("album")
    return {"id": f"yt:{vid}", "title": t["title"],
            "artist": ", ".join(a["name"] for a in t.get("artists") or [] if a.get("name")),
            "album": (album or {}).get("name", "") if isinstance(album, dict) else album or "",
            "secs": t.get("duration_seconds") or seconds(t.get("length") or t.get("duration")),
            "art": re.sub(r"=w\d+-h\d+", "=w240-h240", art), "src": "yt"}


class Online:
    def __init__(self):
        self.lock = threading.Lock()
        self.api = None
        self.streams = {}       # videoId -> (time, url, user agent)
        self.jobs = {}          # videoId -> lock, so one song is never looked up twice at once

    def yt(self):
        if OFFLINE:
            raise OSError("offline")
        with self.lock:
            if not self.api:
                from ytmusicapi import YTMusic
                self.api = YTMusic()
            return self.api

    def suggest(self, q):
        """One quick request: the songs YouTube Music shows while you are still typing."""
        rows = []
        for item in walk(self.yt()._send_request("music/get_search_suggestions", {"input": q}),
                         "musicResponsiveListItemRenderer"):
            cols = ["".join(r["text"] for r in (c.get("text") or {}).get("runs", []))
                    for c in walk(item, "musicResponsiveListItemFlexColumnRenderer")]
            vid = next(walk(item, "videoId"), None)
            info = cols[1].split(" • ") if len(cols) > 1 else []
            if vid and info and info[0] in ("Song", "Video"):
                thumbs = next(walk(item, "thumbnails"), [])
                rows.append(yt_row({"videoId": vid, "title": cols[0], "thumbnails": thumbs,
                                    "artists": [{"name": info[1]}] if len(info) > 1 else [],
                                    "album": cols[2] if len(cols) > 2 else ""}))
        return [r for r in rows if r]

    def songs(self, q):
        return [r for r in map(yt_row, self.yt().search(q, filter="songs", limit=20)) if r]

    def radio(self, vid):
        d = self.yt().get_watch_playlist(videoId=vid, radio=True, limit=25)
        return [r for r in map(yt_row, d.get("tracks") or []) if r and r["id"] != f"yt:{vid}"]

    def lyrics(self, vid):
        browse = self.yt().get_watch_playlist(videoId=vid, limit=1).get("lyrics")
        return (self.yt().get_lyrics(browse) or {}).get("lyrics") or "" if browse else ""

    @staticmethod
    def check(f):
        """For some songs YouTube gives only the first megabyte of an address: ask for all of it."""
        import requests
        with requests.get(f["url"], headers={**(f.get("http_headers") or {}), "Range": "bytes=0-"},
                          timeout=10, stream=True) as r:
            return r.status_code < 400

    def stream(self, vid, fresh=False):
        """(address, user agent, file type) of the plain audio."""
        if OFFLINE:
            raise OSError("offline")
        with self.lock:
            job = self.jobs.setdefault(vid, threading.Lock())
        with job:
            hit = self.streams.get(vid)
            if hit and not fresh and time.time() - hit[0] < 4 * 3600:
                return hit[1:]
            import yt_dlp
            quiet = type("Quiet", (), {k: staticmethod(lambda *a: None) for k in ("debug", "info", "warning", "error")})
            opts = {"quiet": True, "no_warnings": True, "format": "ba/b", "logger": quiet,
                    "socket_timeout": 20, "noplaylist": True}
            # One client only: about 3 s instead of 5-18. The full lookup is the backup.
            fast = {**opts, "extractor_args": {"youtube": {"player_client": ["visionos"],
                                                           "skip": ["hls", "dash", "translated_subs"]}}}
            for o in [opts] if fresh else [fast, opts]:
                try:
                    with yt_dlp.YoutubeDL(o) as y:
                        i = y.extract_info("https://music.youtube.com/watch?v=" + vid, download=False)
                except Exception as e:
                    if o is opts:
                        raise
                    log("fast lookup", vid, repr(e)[:200])
                    continue
                every = {f["format_id"]: f for f in i.get("formats") or [] if f.get("url")}
                picks = [i, *(every[k] for k in ("140", "250", "18") if o is opts and k in every)]
                for f in picks:
                    if self.check(f):
                        hit = (time.time(), f["url"], (f.get("http_headers") or {}).get("User-Agent", ""), f.get("ext", ""))
                        self.streams[vid] = hit
                        return hit[1:]
            raise OSError("YouTube refuses this one")

    def match(self, title, artist, secs, skip=""):
        """The same song by name: for Spotify lists, and when one upload is refused."""
        want, by = set(norm(simple_title(title))), set(norm(artist))
        for row in self.songs(f"{simple_title(title)} {artist}")[:8]:
            if row["id"] != skip and want and len(want & set(norm(row["title"]))) / len(want) > 0.6 \
                    and (not by or by & set(norm(row["artist"]))) \
                    and (not secs or not row["secs"] or abs(row["secs"] - secs) <= 8) \
                    and not (set(norm(row["title"])) - set(norm(title))) & {"slowed", "sped", "karaoke", "cover", "instrumental", "remix", "live"}:
                return row
        return None

    # --- pages: lists of heads, songs, cards and chips that the panel draws as they come
    def page(self, kind, ident, name):
        yt = self.yt()
        head = lambda text: {"t": "head", "title": text}
        songs = lambda ts, **more: [{"t": "song", "song": x} for x in (yt_row({**more, **{k: v for k, v in t.items() if v}}) for t in ts or []) if x]
        pic = lambda t: re.sub(r"=w\d+-h\d+", "=w240-h240", ((t.get("thumbnails") or [{}])[-1] or {}).get("url", ""))

        def card(kind, t, sub="", ident=None):
            return {"t": "card", "kind": kind, "id": ident or t.get("browseId") or t.get("playlistId") or "",
                    "title": t.get("title") or t.get("artist") or t.get("name") or "", "sub": sub, "art": pic(t)}

        def group(text, cards):
            cards = [c for c in cards if c["id"] and c["title"]]
            return [head(text), *cards] if cards else []

        if kind == "search":
            what = {"albums": "album", "artists": "artist", "playlists": "playlist"}[ident]
            rows = []
            for t in yt.search(name, filter=ident, limit=20):
                if what == "artist":
                    t["title"] = t.get("artist") or ", ".join(a["name"] for a in t.get("artists") or [])
                sub = {"album": lambda: " · ".join(filter(None, [", ".join(a["name"] for a in t.get("artists") or []), t.get("year")])),
                       "artist": lambda: "Artist", "playlist": lambda: t.get("author") or ""}[what]()
                rows.append(card(what, t, sub if isinstance(sub, str) else ""))
            return {"title": name, "items": [c for c in rows if c["id"] and c["title"]]}

        if kind == "artist":
            if not ident:
                hit = next((a for a in yt.search(name, filter="artists") if a.get("browseId")), None)
                if not hit:
                    return {"title": name, "items": []}
                ident = hit["browseId"]
            a = yt.get_artist(ident)
            top = a.get("songs") or {}
            tracks = top.get("results") or []
            if top.get("browseId"):
                try:
                    tracks = yt.get_playlist(top["browseId"], limit=30)["tracks"] or tracks
                except Exception as e:
                    log("artist songs", repr(e))
            part = lambda k: (a.get(k) or {}).get("results") or []
            return {"title": a["name"], "sub": f"{a['monthlyListeners']} monthly listeners" if a.get("monthlyListeners") else "",
                    "art": pic(a), "artist": a["name"],
                    "items": [*([head("Popular")] if tracks else []), *songs(tracks[:30]),
                              *group("Albums", [card("album", t, t.get("year") or "") for t in part("albums")]),
                              *group("Singles", [card("album", t, t.get("year") or "") for t in part("singles")]),
                              *group("Fans also like", [card("artist", t, "Artist") for t in part("related")])]}

        if kind == "album":
            if not ident:
                hit = next((a for a in yt.search(name, filter="albums") if a.get("browseId")), None)
                if not hit:
                    return {"title": name, "items": []}
                ident = hit["browseId"]
            a = yt.get_album(ident)
            who = ", ".join(x["name"] for x in a.get("artists") or [])
            rows = songs([{**t, "album": a["title"]} for t in a["tracks"]], thumbnails=a.get("thumbnails"), artists=a.get("artists"))
            return {"title": a["title"], "sub": " · ".join(filter(None, [who, a.get("year"), f"{len(rows)} songs"])),
                    "art": pic(a), "save": True, "items": rows}

        if kind == "playlist":
            a = yt.get_playlist(ident.removeprefix("VL"), limit=200)
            rows = songs(a["tracks"])
            return {"title": a.get("title") or name, "sub": f"{len(rows)} songs", "art": pic(a), "save": True, "items": rows}

        if kind == "mood":
            return {"title": name, "items": [card("playlist", t, "Playlist") for t in yt.get_mood_playlists(ident)[:60]]}

        if kind == "explore":
            zone = os.path.realpath("/etc/localtime")
            here = "IN" if zone.endswith(("Kolkata", "Calcutta")) else "ZZ"
            c = yt.get_charts(here)
            moods = yt.get_mood_categories()
            chips = lambda ts: [{"t": "chips", "items": [{"kind": "mood", "id": m["params"], "title": m["title"]} for m in ts]}]
            names = list(moods)
            return {"title": "Explore", "items": [
                *(x for n in names[:1] for x in [head("Moods"), *chips(moods[n])]),
                *group("Charts", [card("playlist", t, "Chart") for k in ("videos", "languages") for t in (c.get(k) or [])
                                  if isinstance(t, dict)]),
                *group("Top artists", [card("artist", t, "#" + str(t.get("rank") or "")) for t in (c.get("artists") or [])[:15]]),
                *(x for n in names[1:] for x in [head(n), *chips(moods[n])])]}
        raise ValueError(kind)

    def new_from(self, names):
        """Newest albums and singles of the artists you love."""
        cards = []
        for n in names[:8]:
            try:
                for x in self.page("artist", "", n)["items"]:
                    if x["t"] == "card" and x["kind"] == "album":
                        cards.append({**x, "sub": f"{n} · {x['sub']}"})
            except Exception as e:
                log("new", n, repr(e))
        seen = set()
        cards = [c for c in cards if not (c["id"] in seen or seen.add(c["id"]))]
        cards.sort(key=lambda c: c["sub"][-4:], reverse=True)
        return {"title": "New from your artists", "items": cards[:30]}

    def link(self, url):
        """A pasted YouTube or Spotify link."""
        m = re.search(r"open\.spotify\.com/(?:intl-\w+/)?(track|album|playlist|artist)/(\w{22})", url)
        if m:
            import requests
            html = requests.get(f"https://open.spotify.com/embed/{m[1]}/{m[2]}", timeout=20, headers={"User-Agent": "Mozilla/5.0"}).text
            data = re.search(r'id="__NEXT_DATA__"[^>]*>(.*?)</script>', html, re.S)
            e = data and json.loads(data[1])["props"]["pageProps"].get("state", {}).get("data", {}).get("entity")
            if not e:
                raise ValueError("Spotify does not show this link. It may be private.")
            want = [(t["title"], (t.get("subtitle") or "").replace("\xa0", " "), t["duration"] / 1000) for t in e.get("trackList") or []] \
                or [(e["title"], ", ".join(a["name"] for a in e.get("artists") or []), e["duration"] / 1000)]

            def one(w):
                try:
                    return self.match(*w)
                except Exception as x:
                    log("match", w[0], repr(x))
            with ThreadPoolExecutor(4) as pool:
                rows = list(pool.map(one, want))
            found, seen = [], set()
            for x in rows:
                if x and x["id"] not in seen:
                    seen.add(x["id"])
                    found.append({"t": "song", "song": x})
            missing = sum(1 for x in rows if not x)
            return {"title": e.get("title") or e.get("name"), "save": True, "items": found,
                    "sub": f"{len(found)} songs from Spotify" + (f", {missing} not found" if missing else "")
                    + (" · Spotify shows only the first 100" if len(want) >= 100 else "")}
        if re.match(r"https?://([\w-]+\.)?(youtube\.com|youtu\.be)/", url):
            if m := re.search(r"[?&]list=([\w-]+)", url):
                if not m[1].startswith("RD") or m[1].startswith("RDCLAK"):
                    return self.page("playlist", m[1], "")
            if m := re.search(r"browse/(MPRE\w+)", url):
                return self.page("album", m[1], "")
            if m := re.search(r"(?:[?&]v=|youtu\.be/|shorts/)([\w-]{11})", url):
                t = self.yt().get_watch_playlist(videoId=m[1], limit=1)["tracks"][:1]
                return {"title": "From your link", "items": [{"t": "song", "song": x} for x in map(yt_row, t) if x]}
        raise ValueError("Paste a Spotify or YouTube link.")


# ---------------------------------------------------------------- lyrics

def parse_lrc(text):
    lines, shift = [], 0
    m = re.search(r"\[offset:\s*([+-]?\d+)\]", text)
    if m:
        shift = int(m[1]) / 1000
    for raw in text.splitlines():
        stamps = re.findall(r"\[(\d+):(\d+(?:[.:]\d+)?)\]", raw)
        words = re.sub(r"<\d+:\d+(?:\.\d+)?>", "", re.sub(r"\[[^\]]*\]", "", raw)).strip()
        for mm, ss in stamps:
            lines.append({"t": max(0, round(int(mm) * 60 + float(ss.replace(":", ".")) - shift, 2)), "s": words})
    return sorted(lines, key=lambda x: x["t"])


def plain(text):
    return [{"t": -1, "s": l.strip()} for l in text.strip().splitlines()]


def pack(synced, text, source):
    lines = parse_lrc(synced) if synced else []
    if lines:
        return {"synced": True, "lines": lines, "source": source}
    return {"synced": False, "lines": plain(text), "source": source} if text and text.strip() else None


def file_lyrics(path):
    lrc = Path(path).with_suffix(".lrc")
    if lrc.exists():
        return pack(lrc.read_text(errors="replace"), "", "your file")
    try:
        import mutagen
        f = mutagen.File(path)
        tags = f.tags if f is not None else None
        text = ""
        if tags is not None and hasattr(tags, "getall") and tags.getall("USLT"):
            text = tags.getall("USLT")[0].text
        elif tags is not None:
            for k in ("\xa9lyr", "lyrics", "unsyncedlyrics"):
                if k in tags:
                    text = tags[k][0]
                    break
        if text:
            return pack(text, text, "your file")
    except Exception as e:
        log("file lyrics", e)
    return None


CHANGED = re.compile(r"slowed|sped|speed up|reverb|nightcore|remix|live|8d", re.I)


def simple_title(title):
    t = re.sub(r"[\(\[](?:[^\)\]]*)[\)\]]", " ", title)
    return re.sub(r"\s+", " ", t).strip(" -") or title


def lrclib(song):
    import requests
    get = lambda path, **kw: requests.get("https://lrclib.net/api/" + path, params=kw, timeout=15,
                                          headers={"User-Agent": "desktop-lyrics-panel"})
    title, artist, secs = simple_title(song["title"]), song["artist"].split(",")[0].strip(), song["secs"]
    if not artist and " - " in title:       # "Artist - Title" file names
        artist, title = (x.strip() for x in title.split(" - ", 1))
    hits = []
    if artist and secs:
        r = get("get", track_name=title, artist_name=artist, duration=secs)
        hits = [r.json()] if r.status_code == 200 else []
    if not any(h.get("syncedLyrics") for h in hits):
        r = get("search", **({"track_name": title, "artist_name": artist} if artist else {"q": title}))
        if r.status_code == 200:
            hits += r.json()
    want = set(norm(title))
    hits = [h for h in hits if want and len(want & set(norm(h["trackName"]))) / len(want) > 0.6
            and (artist and set(norm(artist)) & set(norm(h["artistName"])) or
                 not artist and secs and abs(h["duration"] - secs) <= 3)]
    # timing is only right for the same recording: the length has to agree
    fits = [h for h in hits if h.get("syncedLyrics") and secs and abs(h["duration"] - secs) <= 3]
    if fits:
        best = min(fits, key=lambda h: abs(h["duration"] - secs))
        return pack(best["syncedLyrics"], best.get("plainLyrics"), "LRCLIB")
    text = next((h["plainLyrics"] for h in hits if h.get("plainLyrics")), "")
    return pack("", text, "LRCLIB")


# ---------------------------------------------------------------- mpv

class Mpv:
    """Talks to mpv over its socket; on_event runs on the reader thread."""
    def __init__(self, on_event):
        self.on_event, self.sock, self.waiting, self.n = on_event, None, {}, 0
        self.lock = threading.Lock()

    def attach(self):
        s = socket.socket(socket.AF_UNIX)
        try:
            s.connect(SOCK)
        except OSError:
            s.close()
            return False
        self.sock = s
        threading.Thread(target=self.read, args=(s,), daemon=True).start()
        for i, p in enumerate(("pause", "duration", "playlist-pos", "idle-active", "paused-for-cache"), 1):
            self.ask("observe_property", i, p)
        return True

    def start(self):
        if self.sock:
            return
        if self.attach():
            return
        subprocess.run(["systemctl", "--user", "stop", UNIT], capture_output=True)
        Path(SOCK).unlink(missing_ok=True)
        r = subprocess.run(["systemd-run", "--user", "--quiet", "--collect", f"--unit={UNIT}", "mpv", "--idle=yes",
                            "--no-video", "--no-terminal", "--force-window=no", "--ytdl=no", "--audio-display=no",
                            "--title=minima-panel-music", "--demuxer-max-bytes=24MiB", "--demuxer-max-back-bytes=8MiB",
                            *os.environ.get("MINIMA_MUSIC_MPV", "").split(),
                            f"--input-ipc-server={SOCK}"], capture_output=True, text=True)
        for _ in range(60):
            if self.attach():
                return
            time.sleep(0.1)
        raise OSError("the player did not start " + r.stderr)

    def read(self, s):
        try:
            for line in s.makefile(encoding="utf-8", errors="replace"):
                m = json.loads(line)
                if "event" in m:
                    self.on_event(m)
                elif m.get("request_id") in self.waiting:
                    slot = self.waiting[m["request_id"]]
                    slot[1] = m
                    slot[0].set()
        except (OSError, ValueError) as e:
            log("mpv link", e)
        if self.sock is s:
            self.sock = None
            self.on_event({"event": "gone"})

    def send(self, *cmd):
        with self.lock:
            if not self.sock:
                return
            try:
                self.sock.sendall((json.dumps({"command": cmd, "async": True}) + "\n").encode())
            except OSError:
                pass

    def ask(self, *cmd):        # never call from the reader thread
        with self.lock:
            if not self.sock:
                return None
            self.n += 1
            n, slot = self.n, [threading.Event(), None]
            self.waiting[n] = slot
            try:
                self.sock.sendall((json.dumps({"command": cmd, "request_id": n}) + "\n").encode())
            except OSError:
                return None
        slot[0].wait(4)
        self.waiting.pop(n, None)
        return (slot[1] or {}).get("data")


# ---------------------------------------------------------------- favourites, playlists, play counts

class Shelf:
    """Kept in library.json; written to a new file first so a crash never loses it."""
    def __init__(self):
        self.path = Path(os.environ.get("MINIMA_MUSIC_LIB", str(Path(__file__).with_name("library.json"))))
        self.lock = threading.RLock()
        self.d = {"songs": {}, "plays": {}, "last": {}, "fav": [], "artists": [], "playlists": {}, "heard": 0, "asked": [],
                  "sound": {"eq": "Normal", "even": False, "speed": 1}}
        try:
            self.d.update(json.loads(self.path.read_text()))
        except FileNotFoundError:
            pass
        except ValueError:
            self.path.replace(self.path.with_suffix(".broken"))     # keep it, never overwrite

    def change(self, fn, song=None):
        with self.lock:
            if song:
                self.d["songs"][song["id"]] = {k: song.get(k, "") for k in ("id", "title", "artist", "album", "secs", "art", "src")}
            fn(self.d)
            tmp = self.path.with_suffix(".tmp")
            tmp.write_text(json.dumps(self.d, ensure_ascii=False))
            tmp.replace(self.path)

    def get(self, ids):
        rows = [self.d["songs"][i] for i in ids if i in self.d["songs"]]
        return [{**s, "plays": self.d["plays"].get(s["id"], 0)} for s in rows
                if s["src"] != "file" or os.path.exists(s["id"][5:])]

    def view(self, files):
        with self.lock:
            d = self.d
            count = {}
            for i, n in d["plays"].items():
                a = d["songs"].get(i, {}).get("artist", "").split(",")[0].split(" & ")[0].strip()
                if a:
                    count[a] = count.get(a, 0) + n
            top = sorted(count, key=lambda a: -count[a])
            return {"fav": self.get(reversed(d["fav"])), "files": files, "heard": round(d["heard"]), "asked": d["asked"],
                    "total": sum(d["plays"].values()), "sound": d["sound"],
                    "top": self.get(sorted(d["plays"], key=lambda i: -d["plays"][i])[:50]),
                    "recent": self.get(sorted(d["last"], key=lambda i: -d["last"][i])[:50]),
                    "playlists": [{"name": n, "songs": self.get(ids)} for n, ids in d["playlists"].items()],
                    "artists": [{"name": a, "fav": True, "plays": count.get(a, 0)} for a in d["artists"]]
                    + [{"name": a, "fav": False, "plays": count[a]} for a in top[:15] if a not in d["artists"]]}


# ---------------------------------------------------------------- the player

class Player:
    def __init__(self):
        self.lib, self.net, self.shelf = Library(), Online(), Shelf()
        self.counted = None     # song whose play is already counted
        self.heard = 0          # seconds listened since the last save
        self.pages = {}         # page key -> (time, page)
        self.mpv = Mpv(self.event)
        self.pool = ThreadPoolExecutor(4)       # searches, lyrics, covers
        self.slow = ThreadPoolExecutor(4)       # stream lookups: seconds each, must not hold up the rest
        self.saver = ThreadPoolExecutor(1)      # downloads, one after another
        self.gen, self.skip = 0, False          # newest "line up the next song"; next pressed before it was ready
        self.work = ThreadPoolExecutor(1)       # everything that changes the playlist, in order
        self.now, self.up, self.mine = None, [], []     # playing, similar songs, songs you queued
        self.byurl = {}         # what mpv plays -> song
        self.recent = []        # ids already played, so the radio does not repeat them
        self.latest = 0         # newest search
        self.wanted = 0         # newest "play this"
        self.retried = {}       # song id -> how often it failed in a row
        self.paused = False
        self.cache = {}         # search text -> online rows

    # --- search
    def search(self, q, n):
        self.latest = n
        q = q.strip()
        local = self.lib.find(q)[:8] if q else []
        emit("results", n=n, rows=local, done=not q)
        if q:
            self.pool.submit(self.search_online, q, n, local)

    def search_online(self, q, n, local):
        key = " ".join(q.casefold().split())
        rows = self.cache.get(key)
        problem = ""
        if rows is None:
            quick = []
            try:
                if n != self.latest:
                    return
                quick = self.net.suggest(q)
                if n == self.latest:
                    emit("results", n=n, rows=self.merge(local, quick), done=False)
                if n != self.latest:
                    return
                rows = self.merge(quick, self.net.songs(q))
                self.cache[key] = rows
            except Exception as e:
                log("search", repr(e))
                rows, problem = quick, "No internet: showing your own songs only."
        if n == self.latest:
            emit("results", n=n, rows=self.merge(local, rows), done=True, problem=problem)

    @staticmethod
    def merge(first, second):
        byid, order = {}, []
        for r in [*first, *second]:
            if r["id"] not in byid:
                byid[r["id"]] = dict(r)
                order.append(r["id"])
            elif not byid[r["id"]]["secs"]:
                byid[r["id"]]["secs"] = r["secs"]       # quick rows have no length yet
        return [byid[i] for i in order][:40]

    # --- library
    def tell_lib(self):
        emit("lib", **self.shelf.view(self.lib.scan()))

    def edit(self, m):
        """Every small change to favourites and playlists."""
        c, song, name = m["cmd"], m.get("song"), (m.get("name") or "").strip()[:80]

        def fn(d):
            if c == "fav":
                d["fav"].remove(song["id"]) if song["id"] in d["fav"] else d["fav"].append(song["id"])
            elif c == "artist" and name:
                d["artists"].remove(name) if name in d["artists"] else d["artists"].append(name)
            elif c == "pl_add" and name:
                ids = d["playlists"].setdefault(name, [])
                if song and song["id"] not in ids:
                    ids.append(song["id"])
            elif c == "pl_remove" and song["id"] in d["playlists"].get(name, []):
                d["playlists"][name].remove(song["id"])
            elif c == "pl_save" and name:
                n, k = name, 2
                while n in d["playlists"]:
                    n, k = f"{name} {k}", k + 1
                for x in m["songs"]:
                    d["songs"][x["id"]] = {k2: x.get(k2, "") for k2 in ("id", "title", "artist", "album", "secs", "art", "src")}
                d["playlists"][n] = list(dict.fromkeys(x["id"] for x in m["songs"]))
            elif c == "pl_rename" and name and m["to"].strip() and m["to"].strip() not in d["playlists"]:
                d["playlists"] = {(m["to"].strip()[:80] if k == name else k): v for k, v in d["playlists"].items()}
            elif c == "asked" and name:
                d["asked"] = [name, *(x for x in d["asked"] if x.casefold() != name.casefold())][:8]
            elif c == "sound":
                d["sound"] = {"eq": m["eq"], "even": bool(m["even"]), "speed": min(2, max(0.5, m["speed"]))}
            elif c == "pl_delete":
                d["playlists"].pop(name, None)
        self.shelf.change(fn, song)
        if c == "sound":
            self.tune()
        self.tell_lib()

    EQ = {"Normal": "", "Bass": "volume=-4dB,bass=g=7:f=110", "Vocal": "volume=-2dB,equalizer=f=2500:t=q:w=1:g=4,bass=g=-2",
          "Treble": "volume=-3dB,treble=g=5", "Party": "volume=-5dB,bass=g=6:f=100,treble=g=4", "Soft": "treble=g=-4,bass=g=1"}

    def tune(self):
        """Sound settings; mpv forgets them when it closes, so this also runs at every start."""
        want = self.shelf.d["sound"]
        chain = ",".join(filter(None, [self.EQ.get(want["eq"], ""), "dynaudnorm=g=15:p=0.9" if want["even"] else ""]))
        self.mpv.ask("set_property", "af", f"lavfi=[{chain}]" if chain else "")
        self.mpv.ask("set_property", "speed", want["speed"])

    def open_page(self, m):
        key = f"{m['kind']}|{m.get('id', '')}|{m.get('name', '')}"
        hit = self.pages.get(key)
        try:
            if not hit or time.time() - hit[0] > 3600 or m["kind"] == "new":
                k = m["kind"]
                page = self.net.link(m["id"]) if k == "link" else self.net.new_from(self.shelf.d["artists"]) if k == "new" \
                    else self.net.page(k, m.get("id", ""), m.get("name", ""))
                hit = self.pages[key] = (time.time(), page)
            emit("page", n=m["n"], **hit[1])
        except Exception as e:
            log("page", key, repr(e))
            text = str(e) if m["kind"] == "link" and isinstance(e, ValueError) else "Could not load this. Check your internet."
            emit("page", n=m["n"], title=m.get("name") or "Sorry", items=[], problem=text)

    def queue_edit(self, m):
        c = m["cmd"]
        if c == "q_remove":
            self.mine = [s for s in self.mine if s["id"] != m["song"]["id"]]
            self.up = [s for s in self.up if s["id"] != m["song"]["id"]]
        elif c == "q_clear":
            self.mine = []
        elif c == "q_shuffle":
            random.shuffle(self.mine)
            random.shuffle(self.up)
        elif c == "radio":
            self.mine = []
            if not self.now or self.now["id"] != m["song"]["id"]:
                self.play(m["song"])
                return
            self.up = []
        self.work.submit(self.guard, self.requeue)

    def download_all(self, songs):
        have = {(tuple(norm(s["title"])), tuple(norm(s["artist"]))) for s in self.lib.scan()}
        todo = [s for s in songs if s["src"] == "yt" and (tuple(norm(s["title"])), tuple(norm(s["artist"]))) not in have]
        for i, s in enumerate(todo, 1):
            self.download(s, f" ({i} of {len(todo)})")
        emit("note", text=f"Finished: {len(todo)} songs saved" if todo else "All of these are saved already")

    def play_all(self, rows, shuffle):
        rows = list(rows)
        if shuffle:
            random.shuffle(rows)
        if rows:
            self.mine = rows[1:]
            self.play(rows[0])

    def count(self, pos, dur):
        song = self.now
        if song and self.counted != song["id"] and pos >= min(30, (dur or 60) / 2):
            self.counted = song["id"]

            heard, self.heard = self.heard, 0

            def fn(d):
                d["heard"] += heard
                d["plays"][song["id"]] = d["plays"].get(song["id"], 0) + 1
                d["last"][song["id"]] = time.time()
            self.shelf.change(fn, song)
            self.tell_lib()

    def mix(self):
        """For you: songs like the ones you play and love most."""
        d = self.shelf.d
        seeds = [i for i in [*sorted(d["plays"], key=lambda i: -d["plays"][i])[:8], *d["fav"][-8:]] if i.startswith("yt:")]
        if not seeds:
            emit("mix", rows=[])
            return
        rows = []
        for i in random.sample(sorted(set(seeds)), min(3, len(set(seeds)))):
            rows += self.net.radio(i[3:])[:15]
        random.shuffle(rows)
        emit("mix", rows=self.merge(rows, []))

    def download(self, song, count=""):
        import requests
        emit("note", text=f"Saving {song['title']}…{count}")
        name = re.sub(r'[\x00-\x1f<>:"/\\|?*%]+', " ", f"{song['artist']} - {song['title']}".strip(" -"))[:90].strip(" .")
        folder = HOME / "Music/Downloaded"
        folder.mkdir(parents=True, exist_ok=True)
        part = folder / f".{song['id'][3:]}.part"
        try:
            self.locate(song)
            _, url, agent, ext = self.net.streams[song["id"][3:]]
            with requests.get(url, headers={"User-Agent": agent, "Range": "bytes=0-"}, stream=True, timeout=20) as r:
                r.raise_for_status()
                size, got = int(r.headers.get("Content-Length") or 0), 0
                with part.open("wb") as f:
                    for block in r.iter_content(1 << 18):
                        got += f.write(block)
            if size and got != size:
                raise OSError("the download stopped early")
            path = str(folder / (name + (".opus" if ext == "webm" else ".m4a")))
            subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", str(part), "-vn", "-c:a", "copy", path], check=True, capture_output=True)
        except Exception as e:
            log("download", repr(e)[:200])
            emit("note", text="Could not save " + song["title"])
            return
        finally:
            part.unlink(missing_ok=True)
        try:
            import mutagen
            f = mutagen.File(path, easy=True)
            f["title"], f["artist"], f["album"] = song["title"], song["artist"], song["album"]
            f.save()
        except Exception as e:
            log("tag", repr(e))
        self.lib.stamp = 0
        self.tell_lib()
        emit("note", text="Saved: " + song["title"])

    # --- playing
    def locate(self, song, fresh=False):
        if song["src"] == "file":
            return song["id"][5:], ""
        vid = song["id"][3:]
        try:
            return self.net.stream(vid, fresh)[:2]
        except Exception:
            other = None if OFFLINE else self.net.match(song["title"], song["artist"], song["secs"], song["id"])
            if not other:
                raise
            log("using another upload of", song["title"])
            hit = self.net.stream(other["id"][3:])
            self.net.streams[vid] = (time.time(), *hit)
            return hit[:2]

    def load(self, song, how):
        url, agent = self.locate(song)
        self.byurl[url] = song
        title = song["title"] + (" - " + song["artist"] if song["artist"] and song["src"] == "yt" else "")
        opts = {"force-media-title": title}
        if agent:
            opts["user-agent"] = agent
        return self.mpv.ask("loadfile", url, how, -1, opts)

    def play(self, song):
        self.wanted += 1
        w = self.wanted
        emit("loading", song=song)
        self.slow.submit(self.guard, self.fetch, song, w)

    def fetch(self, song, w, fresh=False):
        try:
            self.locate(song, fresh)
        except Exception:
            if w == self.wanted:
                raise
            return
        self.work.submit(self.guard, self.do_play, song, w)

    def warm(self, song):
        try:
            self.locate(song)
        except Exception as e:
            log("warm", repr(e))

    def guard(self, fn, *a):
        try:
            fn(*a)
        except Exception as e:
            log(fn.__name__, repr(e))
            emit("problem", text="No internet, or this song can't be played right now." if fn in (self.do_play, self.fetch)
                 else "Something went wrong in the player.")

    def do_play(self, song, w):
        if w != self.wanted:
            return                              # you already picked another one
        if not self.mpv.sock:
            self.mpv.start()
            self.tune()
        self.hush()
        self.gen += 1
        self.up, self.skip = [], False
        self.trim()
        self.load(song, "append")
        count = self.mpv.ask("get_property", "playlist-count") or 1
        self.mpv.ask("set_property", "pause", False)
        self.mpv.ask("playlist-play-index", count - 1)

    def trim(self):
        """Forget what was lined up after the current song."""
        pos, count = self.mpv.ask("get_property", "playlist-pos"), self.mpv.ask("get_property", "playlist-count") or 0
        if pos is None or pos < 0:
            self.mpv.ask("playlist-clear")
            return
        for i in range(count - 1, pos, -1):
            self.mpv.ask("playlist-remove", i)

    def hush(self):
        """Pause the bar's old shuffled playlist (its own mpv) so two songs never play together."""
        names = subprocess.run(["playerctl", "--list-all"], capture_output=True, text=True).stdout.split()
        for name in names:
            if not name.startswith("mpv"):
                continue
            r = subprocess.run(["busctl", "--user", "call", "org.freedesktop.DBus", "/org/freedesktop/DBus",
                                "org.freedesktop.DBus", "GetConnectionUnixProcessID", "s",
                                "org.mpris.MediaPlayer2." + name], capture_output=True, text=True).stdout.split()
            try:
                if b"--title=minima-music\0" in Path(f"/proc/{r[1]}/cmdline").read_bytes():
                    subprocess.run(["playerctl", "-p", name, "pause"], capture_output=True)
            except (OSError, IndexError):
                pass

    def changed(self):
        """mpv moved to another entry: tell the panel, then line up the one after it."""
        pos = self.mpv.ask("get_property", "playlist-pos")
        if pos is None or pos < 0:
            return
        song = self.byurl.get(self.mpv.ask("get_property", f"playlist/{pos}/filename"))
        if not song:
            return
        if song != self.now:
            self.now, self.counted = song, None
            self.recent = [i for i in self.recent if i != song["id"]][-80:] + [song["id"]]
            self.up = [s for s in self.up if s["id"] != song["id"]]
            self.mine = [s for s in self.mine if s["id"] != song["id"]]
            if song["src"] == "file" and not song["art"]:
                song["art"] = file_art(song["id"][5:])
            emit("song", song=song)
            self.pool.submit(self.lyrics, song)
            self.save()
        self.prepare()

    def prepare(self):
        """Look up the next song early and put it in mpv, so next is instant and media keys work."""
        now = self.now
        pos, count = self.mpv.ask("get_property", "playlist-pos"), self.mpv.ask("get_property", "playlist-count") or 0
        if not now or pos is None or 0 <= pos < count - 1:
            self.tell_queue()
            return
        self.gen += 1
        self.slow.submit(self.guard, self.fetch_next, now, self.gen)

    def fetch_next(self, now, gen):
        if len(self.up) < 3:
            self.more(now)
        if gen != self.gen:
            return
        self.tell_queue()
        for song in [*self.mine, *self.up][:3]:
            try:
                self.locate(song)
                self.work.submit(self.guard, self.line_up, song, gen)
                return
            except Exception as e:
                log("next", song["title"], repr(e))
                if gen != self.gen:
                    return
                self.up = [s for s in self.up if s["id"] != song["id"]]
                self.mine = [s for s in self.mine if s["id"] != song["id"]]
        local = [s for s in self.lib.scan() if s["id"] not in self.recent] or self.lib.scan()
        if local and gen == self.gen:           # no internet: carry on with your own files
            self.up = [random.choice(local)]
            self.work.submit(self.guard, self.line_up, self.up[0], gen)

    def line_up(self, song, gen):
        if gen != self.gen:
            return
        self.load(song, "append-play")
        self.tell_queue()
        if self.skip:
            self.do_next()

    def more(self, now):
        try:
            if now["src"] == "file":
                q = (now["artist"] + " " + simple_title(now["title"])).strip()
                want, found = set(norm(simple_title(now["title"]))), self.net.songs(q)
                vid = next((r["id"][3:] for r in found if want & set(norm(r["title"]))), None)
            else:
                vid = now["id"][3:]
            if vid:
                have = {s["id"] for s in [*self.up, *self.mine]} | set(self.recent)
                same = lambda x: (" ".join(norm(simple_title(x["title"]))), " ".join(norm(x["artist"])[:2]))
                names = {same(x) for x in [now, *self.up, *self.mine]}      # other uploads of the same song
                for x in self.net.radio(vid):
                    if x["id"] not in have and same(x) not in names:
                        names.add(same(x))
                        self.up.append(x)
        except Exception as e:
            log("radio", repr(e))

    def queue(self, song):
        self.mine = [s for s in self.mine if s["id"] != song["id"]] + [song]
        self.work.submit(self.guard, self.requeue)

    def requeue(self):
        if self.now and self.mpv.sock:
            self.trim()
            self.prepare()
        elif self.mine:
            self.play(self.mine[0])

    def tell_queue(self):
        emit("queue", rows=[*self.mine[:30], *self.up], mine=len(self.mine))
        self.save()

    def next(self):
        self.work.submit(self.guard, self.do_next)

    def do_next(self):
        pos, count = self.mpv.ask("get_property", "playlist-pos"), self.mpv.ask("get_property", "playlist-count") or 0
        if pos is not None and pos < count - 1:
            self.mpv.ask("set_property", "pause", False)
            self.mpv.ask("playlist-next", "force")
            self.skip = False
        elif self.now:
            self.skip = True                    # goes on as soon as the next one is found
            ahead = [*self.mine, *self.up]
            if ahead:
                emit("loading", song=ahead[0])

    def prev(self):
        at = self.mpv.ask("get_property", "time-pos") or 0
        pos = self.mpv.ask("get_property", "playlist-pos") or 0
        self.mpv.send(*(("seek", 0, "absolute") if at > 5 or pos < 1 else ("playlist-prev", "force")))

    # --- what mpv reports (reader thread: only send and submit here)
    def event(self, m):
        ev, name, data = m["event"], m.get("name"), m.get("data")
        if ev == "gone":
            self.now, self.up = None, []
            emit("stopped")
        elif ev == "end-file" and m.get("reason") == "error":
            log("mpv could not play", m.get("file_error"))
            self.work.submit(self.guard, self.broken, m.get("playlist_entry_id"))
        elif ev in ("playback-restart", "file-loaded"):
            if ev == "playback-restart" and self.now:
                self.retried.pop(self.now["id"], None)
            self.pool.submit(self.tick)
        elif ev == "property-change":
            if name == "pause":
                self.paused = bool(data)
                self.pool.submit(self.tick)
            elif name == "playlist-pos" and data is not None and data >= 0:
                self.work.submit(self.guard, self.changed)
            elif name in ("duration", "paused-for-cache"):
                self.pool.submit(self.tick)

    def broken(self, entry):
        """Network hiccup: try the same address again. Then a new address. Then give up on that song."""
        rows = self.mpv.ask("get_property", "playlist") or []
        at = next((i for i, e in enumerate(rows) if e.get("id") == entry), None)
        song = self.byurl.get(rows[at]["filename"]) if at is not None else None
        tries = self.retried.get(song["id"], 0) if song else 2
        if not song or song["src"] == "file" or tries > 1:
            emit("problem", text="This song would not play.")
            return
        self.retried[song["id"]] = tries + 1
        if tries == 0:
            self.mpv.ask("playlist-play-index", at)
        else:
            self.wanted += 1
            emit("loading", song=song)
            self.slow.submit(self.guard, self.fetch, song, self.wanted, True)

    def tick(self):
        if not self.mpv.sock:
            return
        pos = self.mpv.ask("get_property", "time-pos")
        dur = self.mpv.ask("get_property", "duration") or 0
        self.count(pos or 0, dur)
        emit("tick", pos=pos or 0, dur=dur, paused=self.paused, vol=self.mpv.ask("get_property", "volume") or 0,
             spd=self.mpv.ask("get_property", "speed") or 1, loop=self.mpv.ask("get_property", "loop-file") not in (False, "no", None),
             wait=pos is None or bool(self.mpv.ask("get_property", "paused-for-cache")))

    def lyrics(self, song):
        cached = CACHE / "lyrics" / (hashlib.sha1(song["id"].encode()).hexdigest() + ".json")
        found, failed = None, False
        try:
            if cached.exists():
                found = json.loads(cached.read_text())
            else:
                if song["src"] == "file":
                    found = file_lyrics(song["id"][5:])
                if not found and not OFFLINE:
                    if not song["secs"]:
                        for _ in range(20):
                            song = {**song, "secs": round(self.mpv.ask("get_property", "duration") or 0)}
                            if song["secs"] or self.now["id"] != song["id"]:
                                break
                            time.sleep(0.3)
                    try:
                        found = lrclib(song)
                    except Exception as e:
                        failed = True
                        log("lrclib", repr(e))
                    if not found and song["src"] == "yt":
                        found = pack("", self.net.lyrics(song["id"][3:]), "YouTube Music")
                if found and not failed:
                    cached.parent.mkdir(parents=True, exist_ok=True)
                    cached.write_text(json.dumps(found, ensure_ascii=False))
        except Exception as e:
            failed = True
            log("lyrics", repr(e))
        if self.now and self.now["id"] == song["id"]:
            emit("lyrics", id=song["id"], failed=(failed or OFFLINE) and not found,
                 **(found or {"synced": False, "lines": [], "source": ""}))

    # --- surviving a shell restart
    def save(self):
        try:
            tmp = STATE.with_suffix(".tmp")
            tmp.write_text(json.dumps({"now": self.now, "up": self.up, "mine": self.mine, "recent": self.recent,
                                       "byurl": dict(list(self.byurl.items())[-40:])}))
            tmp.replace(STATE)
        except OSError as e:
            log("save", e)

    def resume(self):
        try:
            s = json.loads(STATE.read_text())
            self.byurl, self.recent, self.up, self.mine = s["byurl"], s["recent"], s["up"], s["mine"]
        except (OSError, ValueError, KeyError):
            return
        self.mpv.attach()


def main():
    p = Player()
    p.work.submit(p.guard, p.resume)
    p.pool.submit(p.lib.scan)
    if not OFFLINE:
        p.pool.submit(lambda: p.guard(p.net.yt))
    emit("ready")

    def beat():                 # keeps the panel's clock honest
        while True:
            time.sleep(5)
            if p.mpv.sock and not p.paused:
                p.heard += 5
                p.tick()
    threading.Thread(target=beat, daemon=True).start()

    for line in sys.stdin:
        try:
            m = json.loads(line)
            c = m["cmd"]
            if c == "search": p.search(m["q"], m["n"])
            elif c == "play": p.play(m["song"])
            elif c == "warm": p.slow.submit(p.warm, m["song"])
            elif c == "queue": p.queue(m["song"])
            elif c == "next": p.next()
            elif c == "prev": p.pool.submit(p.prev)
            elif c == "toggle": p.mpv.send("cycle", "pause")
            elif c == "lib": p.pool.submit(p.guard, p.tell_lib)
            elif c in ("fav", "artist", "pl_add", "pl_remove", "pl_delete", "pl_save", "pl_rename", "asked", "sound"): p.pool.submit(p.guard, p.edit, m)
            elif c == "playall": p.play_all(m["rows"], m.get("shuffle"))
            elif c == "mix": p.pool.submit(p.guard, p.mix)
            elif c == "download": p.saver.submit(p.guard, p.download, m["song"])
            elif c == "page": p.pool.submit(p.guard, p.open_page, m)
            elif c in ("q_remove", "q_clear", "q_shuffle", "radio"): p.queue_edit(m)
            elif c == "download_all": p.saver.submit(p.guard, p.download_all, m["songs"])
            elif c == "volume": p.mpv.send("set_property", "volume", max(0, min(100, m["to"])))
            elif c == "loop": p.mpv.send("set_property", "loop-file", "inf" if m["on"] else "no")
            elif c == "stop": p.mpv.send("set_property", "pause", True)
            elif c == "seek": p.mpv.send("seek", m["to"], "absolute")
        except Exception as e:
            log("command", line.strip()[:200], repr(e))
    os._exit(0)                 # the panel is gone; mpv plays on by itself


if __name__ == "__main__":
    main()

pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Music panel state. The work is done by ~/.local/share/minima-music/music.py, started on first use.
Singleton {
    id: m
    readonly property string dir: Quickshell.env("HOME") + "/.local/share/minima-music/"

    property var song: null           // { id, title, artist, album, secs, art, src }
    property var picked: null         // chosen, still loading
    readonly property var shown: picked || song
    property bool paused: true
    property bool wait: false
    readonly property bool playing: song !== null && !paused
    property real dur: 0
    property real base: 0             // position last reported by mpv, at time `at`
    property real at: 0
    property real pos: 0              // smooth clock between reports
    property bool watched: false      // the panel is open: keep the clock running

    property var lines: []            // [{ t, s }]
    property bool synced: false
    property bool lyricsBusy: false
    property bool lyricsFailed: false
    property string source: ""
    property int line: -1             // lyric line being sung

    property string query: ""
    property var rows: []
    property bool searching: false
    property var queue: []
    property int mine: 0              // how many of queue you added yourself
    property string note: ""

    // ---------- library ----------
    property var lib: ({ fav: [], files: [], top: [], recent: [], playlists: [], artists: [], asked: [], heard: 0, total: 0, sound: { eq: "Normal", even: false, speed: 1 } })
    property var mix: []
    property bool mixing: false
    readonly property var favIds: { const o = {}; for (const s of lib.fav) o[s.id] = true; return o }
    property real volume: 100
    property bool loop: false
    property int sleepLeft: 0         // minutes until the music pauses, 0 = off
    function isFav(s) { return !!s && favIds[s.id] === true }
    function fav(s) { if (s) send({ cmd: "fav", song: s }) }
    function favArtist(n) { send({ cmd: "artist", name: n }) }
    function listAdd(n, s) { send({ cmd: "pl_add", name: n, song: s || null }); if (s) say("Added to " + n) }
    function listRemove(n, s) { send({ cmd: "pl_remove", name: n, song: s }) }
    function listDelete(n) { send({ cmd: "pl_delete", name: n }) }
    function playAll(rows, shuffle) { if (rows.length) send({ cmd: "playall", rows: rows, shuffle: shuffle }) }
    function download(s) { send({ cmd: "download", song: s }) }
    function getMix() { mixing = true; send({ cmd: "mix" }) }
    function setVolume(v) { volume = v; if (song) send({ cmd: "volume", to: Math.round(v) }) }
    function setLoop(on) { loop = on; if (song) send({ cmd: "loop", on: on }) }
    function cycleSleep() { sleepLeft = sleepLeft === 0 ? 15 : sleepLeft <= 15 ? 30 : sleepLeft <= 30 ? 60 : 0 }
    function listSave(n, songs) { send({ cmd: "pl_save", name: n, songs: songs }); say("Saved to your library: " + n) }
    function listRename(n, to) { send({ cmd: "pl_rename", name: n, to: to }) }
    function downloadAll(songs) { send({ cmd: "download_all", songs: songs }) }
    function remember(q) { send({ cmd: "asked", name: q.trim() }) }
    function radio(s) { if (!s) return; send({ cmd: "radio", song: s }); say("Radio: " + s.title) }
    function queueRemove(s) { send({ cmd: "q_remove", song: s }) }
    function queueClear() { send({ cmd: "q_clear" }) }
    function queueShuffle() { send({ cmd: "q_shuffle" }) }
    readonly property var sound: lib.sound
    property real speed: 1
    function setSound(o) { send(Object.assign({ cmd: "sound", eq: sound.eq, even: sound.even, speed: sound.speed }, o)) }
    function copyLink(s) { if (!s || s.src !== "yt") return; Quickshell.execDetached(["wl-copy", "https://music.youtube.com/watch?v=" + s.id.slice(3)]); say("Link copied") }

    // ---------- pages: artist, album, playlist, mood, link ----------
    property int pageN: 0
    property var stack: []            // open pages, the last one is on top
    readonly property var page: stack.length ? stack[stack.length - 1] : null
    property var explore: null
    property int exploreN: -1
    property var found: null          // search with a filter
    property int foundN: -1
    function ask(kind, id, name) { send({ cmd: "page", kind: kind, id: id || "", name: name || "", n: ++pageN }); return pageN }
    function openPage(kind, id, name) { const n = ask(kind, id, name); stack = stack.concat([{ n: n, kind: kind, title: name || "", items: [], busy: true }]) }
    function back() { stack = stack.slice(0, -1) }
    function loadExplore() { if (explore && explore.items.length || exploreN === pageN && pageN > 0) return; explore = null; exploreN = ask("explore") }
    function find(filter, q) { found = null; foundN = ask("search", filter, q.trim()) }
    function gotPage(e) {
        if (e.n === exploreN) explore = e
        else if (e.n === foundN) found = e
        else stack = stack.map(p => p.n === e.n ? Object.assign({}, e, { kind: p.kind }) : p)
    }

    Timer { interval: 60000; repeat: true; running: m.sleepLeft > 0; onTriggered: if (--m.sleepLeft === 0) m.send({ cmd: "stop" }) }

    // ---------- actions ----------
    property int asked: 0
    function search(q) { query = q; asked++; searching = q.trim() !== ""; if (!searching) rows = []; send({ cmd: "search", q: q, n: asked }) }
    function play(s) { picked = s; note = ""; send({ cmd: "play", song: s }) }
    function add(s) { send({ cmd: "queue", song: s }); say("Added: " + s.title) }
    function warm(s) { if (s && s.src === "yt") send({ cmd: "warm", song: s }) }
    function toggle() { if (song) send({ cmd: "toggle" }) }
    function next() { send({ cmd: "next" }) }
    function prev() { send({ cmd: "prev" }) }
    function seek(t) { if (!song) return; send({ cmd: "seek", to: t }); clock(t) }
    function say(t) { note = t; quiet.restart() }
    Timer { id: quiet; interval: 6000; onTriggered: m.note = "" }

    function clock(t) { base = t; at = Date.now(); step() }
    function step() {
        pos = paused || wait ? base : Math.min(dur || 1e9, base + (Date.now() - at) / 1000 * speed)
        if (!synced) { line = -1; return }
        let lo = 0, hi = lines.length      // last line that has started
        while (lo < hi) { const k = (lo + hi) >> 1; if (lines[k].t <= pos + 0.15) lo = k + 1; else hi = k }
        line = lo - 1
    }
    Timer { interval: 150; repeat: true; running: m.watched && m.playing && !m.wait; onTriggered: m.step() }
    onWatchedChanged: if (watched) { start(); step() }

    // ---------- backend ----------
    property var waiting: []          // sent before the backend was up
    property bool up: false
    function start() { back.running = true }
    function send(o) { const l = JSON.stringify(o) + "\n"; if (up) back.write(l); else { waiting = waiting.concat([l]); start() } }

    function got(e) {
        if (e.ev === "ready") { up = true; back.write('{"cmd":"lib"}\n'); for (const l of waiting) back.write(l); waiting = [] }
        else if (e.ev === "results") { if (e.n !== asked) return; rows = e.rows; searching = !e.done; if (e.problem) say(e.problem) }
        else if (e.ev === "song") {
            if (!picked || picked.id === e.song.id) picked = null
            song = e.song; dur = e.song.secs; lines = []; synced = false; source = ""; lyricsBusy = true; lyricsFailed = false; wait = true
            clock(0)
        }
        else if (e.ev === "tick") { if (e.dur) dur = e.dur; paused = e.paused; wait = e.wait; volume = e.vol; speed = e.spd; loop = e.loop; clock(e.pos) }
        else if (e.ev === "lyrics") {
            if (!song || e.id !== song.id) return
            lines = e.lines; synced = e.synced; source = e.source; lyricsFailed = e.failed; lyricsBusy = false; step()
        }
        else if (e.ev === "page") gotPage(e)
        else if (e.ev === "lib") lib = e
        else if (e.ev === "mix") { mix = e.rows; mixing = false }
        else if (e.ev === "note") say(e.text)
        else if (e.ev === "loading") picked = e.song
        else if (e.ev === "queue") { queue = e.rows; mine = e.mine }
        else if (e.ev === "problem") { picked = null; mixing = false; say(e.text) }
        else if (e.ev === "stopped") { song = null; picked = null; paused = true; lines = []; queue = []; line = -1 }
    }

    Process {
        id: back
        command: [m.dir + "venv/bin/python", m.dir + "music.py"]
        stdinEnabled: true
        stdout: SplitParser { onRead: l => { let e; try { e = JSON.parse(l) } catch (x) { return } m.got(e) } }
        stderr: SplitParser { onRead: l => console.warn("music:", l) }
        onRunningChanged: if (!running) { m.up = false; if (m.song) again.restart() }
    }
    Timer { id: again; interval: 2000; onTriggered: m.start() }
    // the shell was restarted while music played: pick it up again
    Process { running: true; command: ["systemctl", "--user", "is-active", "--quiet", "minima-music"]; onExited: c => { if (c === 0) m.start() } }
}

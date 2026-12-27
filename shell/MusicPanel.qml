import QtQuick
import QtQuick.Layouts
import Quickshell

// Music panel (Super+Y): type to search, play it here, lyrics follow the song.
Panel {
    id: root
    name: "music"
    slide: -1
    readonly property bool typing: search.text.trim() !== ""
    property int sel: 0
    property int tab: 0               // 0 lyrics, 1 similar, 2 library, 3 explore
    readonly property bool paged: Music.page !== null
    readonly property bool idle: !typing && !paged
    readonly property bool listing: typing && !paged
    property int filter: 0            // what to search for
    readonly property var filters: ["songs", "albums", "artists", "playlists"]
    property bool more: false         // extra buttons under the player
    property bool renaming: false
    onFilterChanged: look()
    onOpenChanged: renaming = false
    onTabChanged: if (tab === 3) Music.loadExplore()
    function look() { if (!typing) return; const u = search.text.trim(); if (/^https?:/.test(u)) { if (/^https?:\/\/\S*(spotify\.com|youtube\.com|youtu\.be)\/\S{8,}$/.test(u)) Music.openPage("link", u, "Opening link…"); return } if (filter) Music.find(filters[filter], search.text); else Music.search(search.text) }
    function go(x) {
        if (x.kind === "text") { search.text = x.title; search.forceActiveFocus() }
        else { if (typing) Music.remember(search.text); Music.openPage(x.kind, x.id, x.title) }
    }
    function goBack() { if (Music.page.kind === "link") search.text = ""; Music.back() }
    function byName(kind, s) { if (s) Music.openPage(kind, "", kind === "artist" ? s.artist.split(/, | & /)[0] : s.album + " " + s.artist.split(/, | & /)[0]) }
    readonly property var exploring: [].concat(
        Music.lib.asked.length ? [{ t: "head", title: "Recent searches" }, { t: "chips", items: Music.lib.asked.map(q => ({ kind: "text", id: "", title: q })) }] : [],
        Music.lib.artists.some(a => a.fav) ? [{ t: "card", kind: "new", id: "", title: "New from your artists", sub: "Latest albums and singles", art: "" }] : [],
        Music.explore ? Music.explore.items : [])
    property string open: ""          // library page: "", fav, top, recent, files, mix, or "list:<name>"
    property var adding: null         // song waiting for a playlist
    readonly property var page: {
        const l = Music.lib
        if (open.startsWith("list:")) { const p = l.playlists.find(x => x.name === open.slice(5)); return p ? p.songs : [] }
        return open === "mix" ? Music.mix : open ? l[open] : []
    }
    readonly property var shelves: [
        { key: "fav", name: "Favourite songs", n: Music.lib.fav.length }, { key: "top", name: "Most played", n: Music.lib.top.length },
        { key: "recent", name: "Recently played", n: Music.lib.recent.length }, { key: "files", name: "Downloaded songs", n: Music.lib.files.length },
        { key: "mix", name: "Made for you", n: -1 }
    ].concat(Music.lib.playlists.map(p => ({ key: "list:" + p.name, name: p.name, n: p.songs.length, own: true })))
    function show(k) { open = k; if (k === "mix" && !Music.mix.length) Music.getMix() }
    function artist(n) { Music.openPage("artist", "", n) }

    onOpened: search.forceActiveFocus()
    onShownChanged: Music.watched = shown

    function time(s) { s = Math.max(0, Math.floor(s || 0)); return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0") }
    function pick(i) { const s = Music.rows[i]; if (!s || filter) return; Music.remember(search.text); Music.play(s); search.text = "" }
    function move(d) { if (!Music.rows.length) return; sel = Math.max(0, Math.min(Music.rows.length - 1, sel + d)); results.show(sel); settle.restart() }

    Timer { id: debounce; interval: 150; onTriggered: { root.sel = 0; root.look() } }
    Timer { id: settle; interval: 900; onTriggered: if (root.typing) Music.warm(Music.rows[root.sel]) }
    Connections { target: Music; function onRowsChanged() { settle.restart() } }

    Card {
        x: 12; y: 12
        width: 440; height: parent.height - 24

        ColumnLayout {
            anchors.fill: parent; anchors.margins: 14; spacing: 10

            RowLayout {
                Layout.fillWidth: true
                Text { text: "MUSIC"; color: Theme.ink; font { family: Theme.font; pixelSize: 22; weight: Font.Bold } Layout.fillWidth: true }
                Text { visible: Music.searching; text: "searching…"; color: Theme.subInk; font { family: Theme.font; pixelSize: 11; weight: Font.Medium } }
            }

            Item {                    // search box
                Layout.fillWidth: true; implicitHeight: 28
                TextInput {
                    id: search
                    anchors { fill: parent; leftMargin: 2; rightMargin: 22 }
                    verticalAlignment: TextInput.AlignVCenter; clip: true; selectByMouse: true
                    color: Theme.ink; selectionColor: Theme.lavender; selectedTextColor: Theme.lavenderInk
                    font { family: Theme.font; pixelSize: 14; weight: Font.Medium }
                    onTextChanged: {
                        if (root.paged) Music.stack = []
                        if (root.typing) debounce.restart(); else { debounce.stop(); root.filter = 0; Music.search("") }
                    }
                    onAccepted: if (root.typing) root.pick(root.sel)
                    Keys.onDownPressed: root.move(1)
                    Keys.onUpPressed: root.move(-1)
                    Keys.onEscapePressed: { if (root.adding) root.adding = null; else if (root.paged) root.goBack(); else if (text) text = ""; else Theme.close() }
                    Keys.onPressed: e => {
                        if (e.key === Qt.Key_Space && text === "") { Music.toggle(); e.accepted = true }
                        else if (e.modifiers & Qt.ControlModifier && e.key === Qt.Key_Right) { Music.next(); e.accepted = true }
                        else if (e.modifiers & Qt.ControlModifier && e.key === Qt.Key_Left) { Music.prev(); e.accepted = true }
                    }
                    Text { visible: !search.text; anchors.verticalCenter: parent.verticalCenter; text: "Song, artist, or paste a Spotify / YouTube link"; color: Theme.subInk; font: search.font }
                }
                Text {
                    visible: search.text !== ""
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    text: "×"; color: Theme.ink; font { family: Theme.font; pixelSize: 18; weight: Font.Bold }
                    MouseArea { anchors.fill: parent; anchors.margins: -5; cursorShape: Qt.PointingHandCursor; onClicked: { search.text = ""; search.forceActiveFocus() } }
                }
                Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 3; color: Theme.ink }
            }

            Row {                     // tabs
                Layout.fillWidth: true; spacing: 4; visible: root.idle
                Repeater {
                    model: ["Lyrics", "Similar", "Library", "Explore"]
                    Rectangle {
                        id: tb
                        required property string modelData
                        required property int index
                        readonly property bool on: root.tab === index
                        width: (412 - 12) / 4; height: 28
                        color: on ? Theme.navy : tm.containsMouse ? Theme.lavender : "transparent"
                        border.width: on ? 0 : 1.5; border.color: Theme.ink
                        Text { anchors.centerIn: parent; text: tb.modelData; color: tb.on ? Theme.navyInk : tm.containsMouse ? Theme.lavenderInk : Theme.ink; font { family: Theme.font; pixelSize: 12; weight: Font.Bold } }
                        MouseArea { id: tm; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { root.tab = tb.index; root.open = ""; search.forceActiveFocus() } }
                    }
                }
            }

            Row {                     // search filters
                Layout.fillWidth: true; spacing: 4; visible: root.listing
                Repeater {
                    model: ["Songs", "Albums", "Artists", "Playlists"]
                    SmallBtn { required property string modelData; required property int index; implicitHeight: 24; label: modelData; active: root.filter === index; onClicked: { root.filter = index; search.forceActiveFocus() } }
                }
            }

            Item {                    // results while typing, lyrics otherwise
                Layout.fillWidth: true; Layout.fillHeight: true

                FastList {
                    id: results
                    anchors.fill: parent
                    visible: root.listing && root.filter === 0
                    model: ScriptModel { values: Music.rows; objectProp: "id" }     // keeps the scroll place
                    delegate: SongRow {
                        required property var modelData
                        required property int index
                        width: ListView.view.width; song: modelData; sel: root.sel === index
                        onPlay: root.pick(index)
                        onList: root.adding = modelData
                    }
                }
                PageList {            // albums, artists or playlists found
                    anchors.fill: parent; visible: root.listing && root.filter > 0
                    items: Music.found ? Music.found.items : []
                    onOpened: x => root.go(x)
                    Text { anchors.centerIn: parent; visible: !parent.items.length; text: Music.found ? Music.found.problem || "Nothing found" : "Searching…"; color: Theme.subInk; font { family: Theme.font; pixelSize: 13 } }
                }

                PageList {            // explore: recent searches, moods, charts, artists
                    anchors.fill: parent; visible: root.idle && root.tab === 3
                    items: root.exploring
                    onOpened: x => root.go(x)
                    Text { anchors.centerIn: parent; visible: !Music.explore || !!Music.explore.problem; text: Music.explore ? Music.explore.problem || "" : "Loading…"; color: Theme.subInk; font { family: Theme.font; pixelSize: 13 } }
                }

                ColumnLayout {        // an artist, album, playlist, mood or link
                    anchors.fill: parent; spacing: 8; visible: root.paged
                    readonly property var p: Music.page || ({ title: "", items: [] })
                    id: pageCol
                    RowLayout {
                        Layout.fillWidth: true; spacing: 10
                        SmallBtn { label: "‹ Back"; onClicked: root.goBack() }
                        MusicCover { visible: art !== ""; implicitWidth: 52; implicitHeight: 52; art: pageCol.p.art || ""; px: 110 }
                        ColumnLayout {
                            Layout.fillWidth: true; spacing: 0
                            Text { Layout.fillWidth: true; elide: Text.ElideRight; textFormat: Text.PlainText; text: pageCol.p.title; color: Theme.ink; font { family: Theme.font; pixelSize: 16; weight: Font.Bold } }
                            Text { Layout.fillWidth: true; elide: Text.ElideRight; textFormat: Text.PlainText; visible: text !== ""; text: pageCol.p.sub || ""; color: Theme.subInk; font { family: Theme.font; pixelSize: 11 } }
                        }
                    }
                    Row {
                        spacing: 5; visible: pageList.songs.length > 0
                        SmallBtn { label: "Play"; onClicked: Music.playAll(pageList.songs, false) }
                        SmallBtn { label: "Shuffle"; onClicked: Music.playAll(pageList.songs, true) }
                        SmallBtn { visible: pageCol.p.save === true; label: "Add to library"; onClicked: Music.listSave(pageCol.p.title, pageList.songs) }
                        SmallBtn { visible: pageCol.p.save === true; label: "Download all"; onClicked: Music.downloadAll(pageList.songs) }
                        SmallBtn {
                            visible: !!pageCol.p.artist
                            active: Music.lib.artists.some(a => a.fav && a.name === pageCol.p.artist)
                            label: active ? "♥ Following" : "♡ Follow"; onClicked: Music.favArtist(pageCol.p.artist)
                        }
                    }
                    PageList {
                        id: pageList
                        Layout.fillWidth: true; Layout.fillHeight: true
                        items: pageCol.p.items
                        onOpened: x => root.go(x)
                        onList: s => root.adding = s
                        Text { anchors.centerIn: parent; width: parent.width - 40; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap; visible: !pageList.items.length; text: pageCol.p.busy ? "Loading…" : pageCol.p.problem || "Nothing here."; color: Theme.subInk; font { family: Theme.font; pixelSize: 13 } }
                    }
                }

                Row {                 // queue buttons
                    id: qb
                    visible: root.idle && root.tab === 1 && Music.queue.length > 0; spacing: 5
                    SmallBtn { label: "Shuffle"; onClicked: Music.queueShuffle() }
                    SmallBtn { label: "New similar songs"; onClicked: Music.radio(Music.song) }
                    SmallBtn { visible: Music.mine > 0; label: "Clear my queue (" + Music.mine + ")"; onClicked: Music.queueClear() }
                }
                FastList {            // similar songs, coming up next
                    anchors.fill: parent; anchors.topMargin: 28
                    visible: root.idle && root.tab === 1
                    model: ScriptModel { values: Music.queue; objectProp: "id" }
                    delegate: SongRow {
                        required property var modelData
                        width: ListView.view.width; song: modelData; removable: true
                        onPlay: Music.play(modelData)
                        onRemove: Music.queueRemove(modelData)
                        onList: root.adding = modelData
                    }
                }
                Text {
                    anchors.centerIn: parent; visible: root.idle && root.tab === 1 && !Music.queue.length
                    text: Music.song ? "Finding similar songs…" : "Play a song to see similar ones."; color: Theme.subInk; font { family: Theme.font; pixelSize: 13 }
                }

                Flickable {           // library: shelves, playlists, artists
                    id: home
                    anchors.fill: parent; clip: true; boundsBehavior: Flickable.StopAtBounds
                    visible: root.idle && root.tab === 2 && root.open === ""
                    contentHeight: shelfCol.height
                    Column {
                        id: shelfCol
                        width: home.width; spacing: 4
                        Repeater {
                            model: root.shelves
                            Rectangle {
                                id: sh
                                required property var modelData
                                width: shelfCol.width; height: 38
                                color: shh.hovered ? Theme.lavender : Qt.rgba(Theme.ink.r, Theme.ink.g, Theme.ink.b, 0.06)
                                readonly property color fg: shh.hovered ? Theme.lavenderInk : Theme.ink
                                HoverHandler { id: shh }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.show(sh.modelData.key) }
                                Text { anchors { left: parent.left; leftMargin: 12; right: num.left; rightMargin: 8; verticalCenter: parent.verticalCenter } elide: Text.ElideRight; textFormat: Text.PlainText; text: sh.modelData.name; color: sh.fg; font { family: Theme.font; pixelSize: 14; weight: Font.Bold } }
                                Text { id: num; anchors { right: del.visible ? del.left : parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter } text: sh.modelData.n < 0 ? "" : sh.modelData.n; color: sh.fg; font { family: Theme.font; pixelSize: 12 } }
                                RowBtn { id: del; visible: sh.modelData.own === true && shh.hovered; anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter } label: "Delete"; confirm: true; onClicked: Music.listDelete(sh.modelData.name) }
                            }
                        }
                        Text {
                            visible: Music.lib.total > 0; bottomPadding: 4; color: Theme.subInk; font { family: Theme.font; pixelSize: 11; weight: Font.Bold }
                            readonly property int min: Math.round(Music.lib.heard / 60)
                            text: "You listened " + (min >= 60 ? Math.floor(min / 60) + " h " : "") + min % 60 + " min  ·  " + Music.lib.total + (Music.lib.total === 1 ? " play" : " plays")
                        }
                        ClipField { id: fresh; width: parent.width; hint: "New playlist name, then Enter"; onAccepted: { if (text.trim()) Music.listAdd(text.trim(), null); text = "" } }
                        Text { topPadding: 8; text: "ARTISTS"; visible: Music.lib.artists.length > 0; color: Theme.ink; font { family: Theme.font; pixelSize: 11; weight: Font.Bold; letterSpacing: 1 } }
                        Repeater {
                            model: Music.lib.artists
                            Item {
                                id: ar
                                required property var modelData
                                width: shelfCol.width; height: 30
                                Text { anchors { left: parent.left; leftMargin: 12; verticalCenter: parent.verticalCenter } textFormat: Text.PlainText; text: ar.modelData.name + (ar.modelData.plays ? "  ·  " + ar.modelData.plays + " plays" : ""); color: am.containsMouse ? Theme.orange : Theme.ink; font { family: Theme.font; pixelSize: 13; weight: Font.Medium } }
                                MouseArea { id: am; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.artist(ar.modelData.name) }
                                Text { anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter } text: ar.modelData.fav ? "♥" : "♡"; color: ar.modelData.fav ? Theme.red : Theme.ink; font { family: Theme.font; pixelSize: 17 }
                                    MouseArea { anchors.fill: parent; anchors.margins: -5; cursorShape: Qt.PointingHandCursor; onClicked: Music.favArtist(ar.modelData.name) } }
                            }
                        }
                    }
                }

                ColumnLayout {        // one shelf or playlist
                    anchors.fill: parent; spacing: 8
                    visible: root.idle && root.tab === 2 && root.open !== ""
                    RowLayout {
                        Layout.fillWidth: true; spacing: 6
                        SmallBtn { label: "‹ Back"; onClicked: root.open = "" }
                        Text { Layout.fillWidth: true; elide: Text.ElideRight; textFormat: Text.PlainText; text: (root.shelves.find(x => x.key === root.open) || { name: "" }).name; color: Theme.ink; font { family: Theme.font; pixelSize: 15; weight: Font.Bold } }
                        SmallBtn { visible: root.open === "mix"; label: "New mix"; onClicked: Music.getMix() }
                        SmallBtn { visible: root.open.startsWith("list:"); label: "Rename"; active: root.renaming; onClicked: root.renaming = !root.renaming }
                        SmallBtn { visible: root.page.some(x => x.src === "yt"); label: "Download"; onClicked: Music.downloadAll(root.page) }
                        SmallBtn { label: "Play all"; onClicked: Music.playAll(root.page, false) }
                        SmallBtn { label: "Shuffle"; onClicked: Music.playAll(root.page, true) }
                    }
                    ClipField {
                        visible: root.renaming; Layout.fillWidth: true; hint: "New name, then Enter"
                        onVisibleChanged: if (visible) focusIt()
                        onAccepted: { const n = text.trim(); text = ""; if (n && !Music.lib.playlists.some(x => x.name === n)) { Music.listRename(root.open.slice(5), n); root.open = "" } root.renaming = false }
                    }
                    FastList {
                        Layout.fillWidth: true; Layout.fillHeight: true
                        model: ScriptModel { values: root.page; objectProp: "id" }
                        delegate: SongRow {
                            required property var modelData
                            width: ListView.view.width; song: modelData; removable: root.open.startsWith("list:")
                            onPlay: { const p = root.page, i = p.findIndex(x => x.id === modelData.id); Music.playAll(p.slice(i).concat(p.slice(0, i)), false) }
                            onList: root.adding = modelData
                            onRemove: Music.listRemove(root.open.slice(5), modelData)
                        }
                        Text { anchors.centerIn: parent; visible: !root.page.length; text: root.open === "mix" ? (Music.mixing ? "Making your mix…" : "Play or ♥ a few online songs first.") : "Nothing here yet."; color: Theme.subInk; font { family: Theme.font; pixelSize: 13 } }
                    }
                }

                Rectangle {           // add to playlist
                    anchors.fill: parent; z: 5; color: Theme.panel; visible: root.adding !== null
                    onVisibleChanged: if (!visible) search.forceActiveFocus()
                    MouseArea { anchors.fill: parent }
                    Column {
                        anchors.fill: parent; spacing: 6
                        Text { width: parent.width; elide: Text.ElideRight; textFormat: Text.PlainText; text: root.adding ? "Add “" + root.adding.title + "” to" : ""; color: Theme.ink; font { family: Theme.font; pixelSize: 14; weight: Font.Bold } }
                        ClipField { width: parent.width; hint: "New playlist name, then Enter"; onAccepted: { if (text.trim()) { Music.listAdd(text.trim(), root.adding); root.adding = null } text = "" } }
                        Repeater {
                            model: Music.lib.playlists
                            SmallBtn { required property var modelData; width: 412; implicitHeight: 32; label: modelData.name; onClicked: { Music.listAdd(modelData.name, root.adding); root.adding = null } }
                        }
                        SmallBtn { label: "Cancel"; onClicked: root.adding = null }
                    }
                }

                Text {
                    anchors.centerIn: parent
                    visible: root.listing && root.filter === 0 && !Music.rows.length && !Music.searching && !debounce.running
                    text: "No songs found"; color: Theme.subInk; font { family: Theme.font; pixelSize: 13 }
                }

                ListView {            // lyrics
                    id: ly
                    anchors.fill: parent
                    visible: root.idle && root.tab === 0 && Music.lines.length > 0
                    clip: true; spacing: 10; boundsBehavior: Flickable.StopAtBounds
                    model: Music.lines
                    property bool free: false       // you scrolled: stop following for a moment
                    readonly property int cur: Music.line
                    header: Item { width: 1; height: Music.synced ? ly.height * 0.35 : 4 }
                    footer: Item { width: 1; height: Music.synced ? ly.height * 0.5 : 4 }
                    function follow(quick) {
                        if (free || !Music.synced || !visible) return
                        const from = contentY
                        positionViewAtIndex(Math.max(0, cur), ListView.Center)
                        const to = contentY
                        if (quick || Math.abs(to - from) > height) return
                        contentY = from; glide.stop(); glide.from = from; glide.to = to; glide.start()
                    }
                    onCurChanged: follow(false)
                    onModelChanged: { free = false; glide.stop(); Qt.callLater(() => { positionViewAtBeginning(); follow(true) }) }
                    onVisibleChanged: if (visible) Qt.callLater(() => follow(true))
                    onMovementStarted: { free = true; glide.stop(); back.restart() }
                    NumberAnimation { id: glide; target: ly; property: "contentY"; duration: 380; easing.type: Easing.OutCubic }
                    Timer { id: back; interval: 4000; onTriggered: { ly.free = false; ly.follow(false) } }
                    WheelHandler {
                        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                        onWheel: w => {
                            ly.free = true; glide.stop(); back.restart()
                            const d = w.pixelDelta.y ? w.pixelDelta.y * 1.8 : w.angleDelta.y
                            ly.contentY = Math.max(ly.originY, Math.min(ly.originY + ly.contentHeight - ly.height, ly.contentY - d))
                        }
                    }
                    delegate: Text {
                        id: lt
                        required property var modelData
                        required property int index
                        readonly property bool now: index === ly.cur
                        width: ListView.view.width - 8
                        text: modelData.s || (Music.synced ? "♪" : " ")
                        textFormat: Text.PlainText; wrapMode: Text.Wrap
                        color: Theme.ink
                        opacity: !Music.synced ? 0.9 : now ? 1 : lm.containsMouse ? 0.75 : index < ly.cur ? 0.3 : 0.45
                        font { family: Theme.font; pixelSize: Music.synced ? 19 : 14; weight: Music.synced ? Font.Bold : Font.Medium }
                        Behavior on opacity { NumberAnimation { duration: 220 } }
                        MouseArea { id: lm; anchors.fill: parent; enabled: Music.synced; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { ly.free = false; Music.seek(lt.modelData.t) } }
                    }
                }
                Text {
                    anchors.centerIn: parent; width: parent.width - 40
                    visible: root.idle && root.tab === 0 && !Music.lines.length
                    horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap
                    text: Music.picked ? "Loading…" : !Music.song ? "Search for a song to start.\nLyrics show up here."
                        : Music.lyricsBusy ? "Looking for lyrics…" : Music.lyricsFailed ? "Could not load lyrics: no internet." : "No lyrics found for this song."
                    color: Theme.subInk; font { family: Theme.font; pixelSize: 13 }
                }
            }

            Text {                    // messages
                Layout.fillWidth: true; visible: text !== ""
                text: Music.note; elide: Text.ElideRight; textFormat: Text.PlainText
                color: Theme.ink; font { family: Theme.font; pixelSize: 11; weight: Font.Bold }
            }

            ColumnLayout {            // now playing
                Layout.fillWidth: true; spacing: 8
                visible: Music.shown !== null
                Rectangle { Layout.fillWidth: true; implicitHeight: 1.5; color: Theme.ink }

                RowLayout {
                    Layout.fillWidth: true; spacing: 12
                    MusicCover { implicitWidth: 60; implicitHeight: 60; art: Music.shown ? Music.shown.art : ""; px: 120 }
                    ColumnLayout {
                        Layout.fillWidth: true; spacing: 1
                        Text { Layout.fillWidth: true; elide: Text.ElideRight; textFormat: Text.PlainText; text: Music.shown ? Music.shown.title : ""; color: Theme.ink; font { family: Theme.font; pixelSize: 15; weight: Font.Bold } }
                        Text { Layout.fillWidth: true; elide: Text.ElideRight; textFormat: Text.PlainText; visible: text !== ""; text: Music.picked ? "Loading…" : Music.shown ? Music.shown.artist : ""; color: wa.containsMouse ? Theme.orange : Theme.subInk; font { family: Theme.font; pixelSize: 12 }
                            MouseArea { id: wa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.byName("artist", Music.shown) } }
                    }
                    Key { kind: "prev"; onClicked: Music.prev() }
                    Key { kind: Music.playing ? "pause" : "play"; big: true; onClicked: Music.toggle() }
                    Key { kind: "next"; onClicked: Music.next() }
                }

                Row {                 // song buttons
                    spacing: 5
                    SmallBtn { label: Music.isFav(Music.song) ? "♥ Favourite" : "♡ Favourite"; active: Music.isFav(Music.song); onClicked: Music.fav(Music.song) }
                    SmallBtn { label: "+ Playlist"; onClicked: root.adding = Music.song }
                    SmallBtn { visible: Music.song !== null && Music.song.src === "yt"; label: "Save"; onClicked: Music.download(Music.song) }
                    SmallBtn { label: "Repeat"; active: Music.loop; onClicked: Music.setLoop(!Music.loop) }
                    SmallBtn { label: Music.sleepLeft ? "Sleep " + Music.sleepLeft + "m" : "Sleep"; active: Music.sleepLeft > 0; onClicked: Music.cycleSleep() }
                    SmallBtn { label: "More"; active: root.more; onClicked: root.more = !root.more }
                    Item {            // volume
                        width: 50; height: 20
                        Rectangle { anchors.verticalCenter: parent.verticalCenter; width: parent.width; height: 4; color: Theme.ink; opacity: 0.2 }
                        Rectangle { anchors.verticalCenter: parent.verticalCenter; width: parent.width * Music.volume / 100; height: 4; color: Theme.ink }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; preventStealing: true
                            function put(x) { Music.setVolume(Math.max(0, Math.min(100, x / width * 100))) }
                            onPressed: e => put(e.x); onPositionChanged: e => put(e.x); onWheel: w => Music.setVolume(Math.max(0, Math.min(100, Music.volume + (w.angleDelta.y > 0 ? 5 : -5)))) }
                    }
                }

                Row {
                    visible: root.more; spacing: 5
                    SmallBtn { label: "Go to artist"; onClicked: root.byName("artist", Music.song) }
                    SmallBtn { visible: Music.song !== null && Music.song.album !== ""; label: "Go to album"; onClicked: root.byName("album", Music.song) }
                    SmallBtn { label: "Start radio"; onClicked: Music.radio(Music.song) }
                    SmallBtn { visible: Music.song !== null && Music.song.src === "yt"; label: "Copy link"; onClicked: Music.copyLink(Music.song) }
                }
                Row {                 // sound
                    visible: root.more; spacing: 5
                    Repeater {
                        model: ["Normal", "Bass", "Vocal", "Treble", "Party", "Soft"]
                        SmallBtn { required property string modelData; label: modelData; active: Music.sound.eq === modelData; onClicked: Music.setSound({ eq: modelData }) }
                    }
                    SmallBtn { label: "Even"; active: Music.sound.even; onClicked: Music.setSound({ even: !Music.sound.even }) }
                    SmallBtn { label: Music.sound.speed + "×"; active: Music.sound.speed !== 1; onClicked: { const v = [1, 1.25, 1.5, 0.75], i = v.indexOf(Music.sound.speed); Music.setSound({ speed: v[(i + 1) % 4] }) } }
                }

                Item {                // seek bar
                    id: bar
                    Layout.fillWidth: true; implicitHeight: 14
                    readonly property real part: sm.pressed ? sm.at : Music.dur > 0 ? Math.min(1, Music.pos / Music.dur) : 0
                    Rectangle { anchors.verticalCenter: parent.verticalCenter; width: parent.width; height: 4; color: Theme.ink; opacity: 0.2 }
                    Rectangle { anchors.verticalCenter: parent.verticalCenter; width: parent.width * bar.part; height: 4; color: Theme.orange }
                    Rectangle { anchors.verticalCenter: parent.verticalCenter; x: (parent.width - width) * bar.part; width: 10; height: 10; radius: 5; color: Theme.orange }
                    MouseArea {
                        id: sm
                        property real at: 0
                        anchors.fill: parent; anchors.topMargin: -4; anchors.bottomMargin: -4; cursorShape: Qt.PointingHandCursor; preventStealing: true
                        function put(x) { at = Math.max(0, Math.min(1, x / width)) }
                        onPressed: e => put(e.x)
                        onPositionChanged: e => put(e.x)
                        onReleased: Music.seek(at * Music.dur)
                    }
                }
                RowLayout {
                    Layout.fillWidth: true
                    Text { text: root.time(sm.pressed ? sm.at * Music.dur : Music.pos); color: Theme.subInk; font { family: Theme.font; pixelSize: 11 } }
                    Text {
                        Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight; textFormat: Text.PlainText
                        text: Music.queue.length ? "Next: " + Music.queue[0].title : ""
                        color: Theme.subInk; font { family: Theme.font; pixelSize: 11 }
                    }
                    Text { text: root.time(Music.dur); color: Theme.subInk; font { family: Theme.font; pixelSize: 11 } }
                }
            }
        }
    }

    component Key: Rectangle {        // previous / play / pause / next, drawn flat
        id: key
        property string kind
        property bool big: false
        signal clicked
        implicitWidth: big ? 44 : 32; implicitHeight: implicitWidth
        color: big ? (km.containsMouse ? Theme.orange : Theme.navy) : km.containsMouse ? Theme.lavender : "transparent"
        readonly property color ic: big ? (km.containsMouse ? Theme.orangeInk : Theme.navyInk) : km.containsMouse ? Theme.lavenderInk : Theme.ink
        onIcChanged: cn.requestPaint()
        onKindChanged: cn.requestPaint()
        Canvas {
            id: cn
            anchors.centerIn: parent; width: 16; height: 16
            onPaint: {
                const g = getContext("2d"); g.reset(); g.fillStyle = key.ic
                const tri = (a, b) => { g.beginPath(); g.moveTo(a, 1); g.lineTo(b, 8); g.lineTo(a, 15); g.closePath(); g.fill() }
                if (key.kind === "pause") { g.fillRect(2, 1, 4, 14); g.fillRect(10, 1, 4, 14) }
                else if (key.kind === "play") tri(3, 15)
                else if (key.kind === "next") { tri(2, 11); g.fillRect(11.5, 1, 2.5, 14) }
                else { tri(14, 5); g.fillRect(2, 1, 2.5, 14) }
            }
        }
        MouseArea { id: km; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: key.clicked() }
    }
}

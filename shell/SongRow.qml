import QtQuick

// One song in any list of the music panel. Buttons show while the mouse is on it.
Rectangle {
    id: r
    property var song
    property bool sel: false
    property bool removable: false
    readonly property bool hot: hh.hovered || sel
    readonly property color fg: sel ? Theme.navyInk : Theme.ink
    signal play
    signal list                       // "add to playlist"
    signal remove
    height: 50
    color: sel ? Theme.navy : hh.hovered ? Qt.rgba(Theme.ink.r, Theme.ink.g, Theme.ink.b, 0.08) : "transparent"
    function time(s) { return Math.floor(s / 60) + ":" + String(Math.floor(s % 60)).padStart(2, "0") }
    HoverHandler { id: hh }
    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; acceptedButtons: Qt.LeftButton | Qt.RightButton; onClicked: e => e.button === Qt.RightButton ? Music.radio(r.song) : r.play() }   // right-click: radio
    MusicCover { id: cv; x: 5; anchors.verticalCenter: parent.verticalCenter; width: 40; height: 40; art: r.song.art }
    Column {
        anchors { left: cv.right; leftMargin: 10; right: side.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
        Text { width: parent.width; elide: Text.ElideRight; textFormat: Text.PlainText; text: r.song.title; color: Music.song && Music.song.id === r.song.id && !r.sel ? Theme.orange : r.fg; font { family: Theme.font; pixelSize: 13; weight: Font.Bold } }
        Text { width: parent.width; elide: Text.ElideRight; textFormat: Text.PlainText; opacity: 0.65; color: r.fg; font { family: Theme.font; pixelSize: 11 }
            text: [r.song.plays ? r.song.plays + (r.song.plays === 1 ? " play" : " plays") : "", r.song.src === "file" ? "On this laptop" : "", r.song.artist].filter(x => x).join("  ·  ") }
    }
    Row {
        id: side
        anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter } spacing: 4
        RowBtn { visible: r.hot; sel: r.sel; label: "Next"; onClicked: Music.add(r.song) }
        RowBtn { visible: r.hot; sel: r.sel; label: "+ List"; onClicked: r.list() }
        RowBtn { visible: r.hot && r.song.src === "yt"; sel: r.sel; label: "Save"; onClicked: Music.download(r.song) }
        RowBtn { visible: r.hot && r.removable; sel: r.sel; label: "×"; onClicked: r.remove() }
        Text { anchors.verticalCenter: parent.verticalCenter; visible: !r.hot && r.song.secs > 0; text: r.time(r.song.secs); opacity: 0.65; color: r.fg; font { family: Theme.font; pixelSize: 11 } }
        Text {
            readonly property bool on: Music.isFav(r.song)
            anchors.verticalCenter: parent.verticalCenter; visible: r.hot || on
            text: on ? "♥" : "♡"; color: on ? Theme.red : r.fg; font { family: Theme.font; pixelSize: 17 }
            MouseArea { anchors.fill: parent; anchors.margins: -4; cursorShape: Qt.PointingHandCursor; onClicked: Music.fav(r.song) }
        }
    }
}

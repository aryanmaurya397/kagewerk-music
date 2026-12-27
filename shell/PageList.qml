import QtQuick

// Draws a page from the backend: headings, songs, cards (album, artist, playlist) and chips.
FastList {
    id: pl
    property var items: []
    signal list(var song)             // "add to playlist"
    signal opened(var item)
    readonly property var songs: items.filter(x => x.t === "song").map(x => x.song)
    function playFrom(s) { const i = songs.findIndex(x => x.id === s.id); Music.playAll(songs.slice(i).concat(songs.slice(0, i)), false) }
    property string before            // same content again: keep the scroll place
    onItemsChanged: { const j = JSON.stringify(items); if (j !== before) { before = j; model = items } }
    delegate: Loader {
        id: ld
        required property var modelData
        width: ListView.view.width
        sourceComponent: modelData.t === "song" ? songC : modelData.t === "card" ? cardC : modelData.t === "chips" ? chipC : headC
        Component {
            id: headC
            Text { topPadding: 8; bottomPadding: 2; text: ld.modelData.title; textFormat: Text.PlainText; color: Theme.ink; font { family: Theme.font; pixelSize: 15; weight: Font.Bold } }
        }
        Component {
            id: songC
            SongRow { song: ld.modelData.song; onPlay: pl.playFrom(song); onList: pl.list(song) }
        }
        Component {
            id: cardC
            Rectangle {
                height: 50
                color: ch.hovered ? Theme.lavender : "transparent"
                readonly property color fg: ch.hovered ? Theme.lavenderInk : Theme.ink
                HoverHandler { id: ch }
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: pl.opened(ld.modelData) }
                MusicCover { id: pic; x: 5; anchors.verticalCenter: parent.verticalCenter; width: 40; height: 40; art: ld.modelData.art }
                Column {
                    anchors { left: pic.right; leftMargin: 10; right: go.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
                    Text { width: parent.width; elide: Text.ElideRight; textFormat: Text.PlainText; text: ld.modelData.title; color: parent.parent.fg; font { family: Theme.font; pixelSize: 13; weight: Font.Bold } }
                    Text { width: parent.width; elide: Text.ElideRight; textFormat: Text.PlainText; visible: text !== ""; text: ld.modelData.sub; opacity: 0.65; color: parent.parent.fg; font { family: Theme.font; pixelSize: 11 } }
                }
                Text { id: go; anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter } text: "›"; color: parent.fg; font { family: Theme.font; pixelSize: 20; weight: Font.Bold } }
            }
        }
        Component {
            id: chipC
            Flow {
                spacing: 6
                Repeater { model: ld.modelData.items; SmallBtn { required property var modelData; implicitHeight: 26; label: modelData.title; onClicked: pl.opened(modelData) } }
            }
        }
    }
}

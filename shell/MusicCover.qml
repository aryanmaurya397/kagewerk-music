import QtQuick

// Album picture with a note while there is none.
Rectangle {
    id: c
    property string art
    property int px: 80
    color: Theme.lavender
    Text { anchors.centerIn: parent; visible: pic.status !== Image.Ready; text: "♪"; color: Theme.lavenderInk; font { family: Theme.font; pixelSize: c.height * 0.45; weight: Font.Bold } }
    Image { id: pic; anchors.fill: parent; source: c.art; asynchronous: true; fillMode: Image.PreserveAspectCrop; sourceSize { width: c.px; height: c.px } }
}

import QtQuick

// Flat panel surface; swallows clicks so they don't close the panel.
Rectangle {
    color: Theme.panel
    Behavior on color { ColorAnimation { duration: 400 } }
    MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onWheel: w => w.accepted = true }
}

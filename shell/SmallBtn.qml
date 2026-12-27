import QtQuick

// Small outlined button used inside panels.
Rectangle {
    id: b
    property string label
    property bool active: false
    signal clicked
    implicitWidth: t.implicitWidth + 14; implicitHeight: 20
    color: active || m.containsMouse ? Theme.navy : "transparent"
    border.width: 1.5; border.color: Theme.ink
    Text { id: t; anchors.centerIn: parent; text: b.label; color: b.active || m.containsMouse ? Theme.navyInk : Theme.ink; font { family: Theme.font; pixelSize: 9; weight: Font.Bold } }
    MouseArea { id: m; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: b.clicked() }
}

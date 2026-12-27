import QtQuick

// Small button inside a list row; sel = the row is highlighted (dark).
Rectangle {
    id: b
    property string label
    property bool sel: false
    property bool confirm: false      // ask "Sure?" and act on the second click
    property bool armed: false
    signal clicked
    width: t.implicitWidth + 12; height: 18
    implicitWidth: width; implicitHeight: height
    color: armed ? Theme.red : m.containsMouse ? Theme.orange : (sel ? Theme.navyInk : Theme.panel)
    border.width: 1; border.color: sel ? Theme.navyInk : Theme.ink
    onVisibleChanged: armed = false
    Text { id: t; anchors.centerIn: parent; text: b.armed ? "Sure?" : b.label; color: b.armed ? "#ffffff" : m.containsMouse ? Theme.orangeInk : Theme.ink; font { family: Theme.font; pixelSize: 9; weight: Font.Bold } }
    MouseArea {
        id: m; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
        onClicked: { if (b.confirm && !b.armed) { b.armed = true; calm.restart() } else { b.armed = false; b.clicked() } }
    }
    Timer { id: calm; interval: 3000; onTriggered: b.armed = false }
}

import QtQuick
import Quickshell
import Quickshell.Wayland

// Shared pop-up shell: full-screen click-catcher + keyboard focus + slide-in.
PanelWindow {
    id: p
    property string name
    property bool dim: false
    property int slide: -1          // -1 from left, 1 from right, 0 fade/scale
    default property alias content: holder.data
    readonly property bool shown: Theme.openPanel === name
    signal opened

    visible: shown
    anchors { left: true; right: true; top: true; bottom: true }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "minima-" + name
    WlrLayershell.keyboardFocus: shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    color: dim ? Qt.rgba(0, 0, 0, 0.0) : "transparent"

    onShownChanged: if (shown) { enter.restart(); p.opened() }

    MouseArea { anchors.fill: parent; onClicked: Theme.close() }

    Item {
        id: holder
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: Theme.close()
        transform: Translate { id: tr }
    }

    ParallelAnimation {
        id: enter
        NumberAnimation { target: holder; property: "opacity"; from: 0; to: 1; duration: 220; easing.type: Easing.OutCubic }
        NumberAnimation { target: tr; property: "x"; from: p.slide * 40; to: 0; duration: 320; easing.type: Easing.OutCubic }
        NumberAnimation { target: holder; property: "scale"; from: p.slide === 0 ? 0.96 : 1; to: 1; duration: 280; easing.type: Easing.OutCubic }
    }
}

import QtQuick

// ListView with a quick, smooth wheel, a scrollbar you can drag, and no jumping when rows change.
Item {
    id: f
    property alias list: v
    property alias model: v.model
    property alias delegate: v.delegate
    property alias count: v.count
    property real notch: 240          // pixels per mouse-wheel notch: raise for faster scrolling
    property real padSpeed: 1.8       // touchpad: 1 = exactly as far as your fingers
    readonly property real minY: v.originY
    readonly property real maxY: Math.max(v.originY, v.originY + v.contentHeight - v.height)
    property real goal: 0

    function show(i) { glide.stop(); v.positionViewAtIndex(i, ListView.Contain) }
    function toTop() { glide.stop(); v.positionViewAtBeginning() }
    function glideTo(y) {
        goal = Math.max(minY, Math.min(maxY, y))
        glide.stop(); glide.from = v.contentY; glide.to = goal; glide.start()
    }
    function page(d) { glideTo((glide.running ? goal : v.contentY) + d * v.height * 0.9) }

    NumberAnimation { id: glide; target: v; property: "contentY"; duration: 170; easing.type: Easing.OutCubic }

    ListView {
        id: v
        anchors { fill: parent; rightMargin: 12 }
        clip: true; spacing: 5
        boundsBehavior: Flickable.StopAtBounds
        highlightFollowsCurrentItem: false
        cacheBuffer: 600
        onMovementStarted: glide.stop()

        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: w => {
                if (w.pixelDelta.y) { glide.stop(); v.contentY = Math.max(f.minY, Math.min(f.maxY, v.contentY - w.pixelDelta.y * f.padSpeed)) }
                else f.glideTo((glide.running ? f.goal : v.contentY) - w.angleDelta.y / 120 * f.notch)
                w.accepted = true
            }
        }
    }

    Item {                            // scrollbar
        id: track
        visible: v.contentHeight > v.height + 1
        anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
        width: 9
        readonly property real room: height - thumb.height
        Rectangle { anchors.horizontalCenter: parent.horizontalCenter; width: 1.5; height: parent.height; color: Theme.ink; opacity: 0.25 }
        Rectangle {
            id: thumb
            width: parent.width; height: Math.max(36, track.height * Math.min(1, v.height / Math.max(1, v.contentHeight)))
            y: f.maxY > f.minY ? Math.max(0, Math.min(1, (v.contentY - f.minY) / (f.maxY - f.minY))) * track.room : 0
            color: drag.containsMouse || drag.pressed ? Theme.orange : Theme.ink
        }
        MouseArea {
            id: drag
            anchors.fill: parent; anchors.leftMargin: -3
            hoverEnabled: true; preventStealing: true
            property real grab: 0
            function go(y) { glide.stop(); v.contentY = f.minY + Math.max(0, Math.min(1, (y - grab) / Math.max(1, track.room))) * (f.maxY - f.minY) }
            onPressed: e => { const on = e.y >= thumb.y && e.y <= thumb.y + thumb.height; grab = on ? e.y - thumb.y : thumb.height / 2; if (!on) go(e.y) }
            onPositionChanged: e => { if (pressed) go(e.y) }
        }
    }
}

import QtQuick

// Labelled text box for the clipboard forms: one line, or tall when area is set.
Column {
    id: f
    property string label
    property string hint: ""
    property bool area: false
    property bool secret: false
    property bool readOnly: false
    property real areaHeight: 110
    readonly property Item input: area ? ed : inp
    property string text: ""          // two-way: setting it fills the box, typing updates it
    signal accepted
    spacing: 3
    function focusIt() { input.forceActiveFocus() }
    onTextChanged: { if (input.text !== text) input.text = text }

    Text { visible: f.label !== ""; text: f.label; color: Theme.ink; font { family: Theme.font; pixelSize: 9; weight: Font.Bold; letterSpacing: 1 } }
    Rectangle {
        width: f.width; height: f.area ? f.areaHeight : 28
        color: "transparent"
        border.width: f.input.activeFocus ? 2.5 : 1.5
        border.color: f.input.activeFocus ? Theme.ink : Qt.rgba(Theme.ink.r, Theme.ink.g, Theme.ink.b, 0.45)
        TextInput {
            id: inp
            visible: !f.area; enabled: visible
            anchors { fill: parent; leftMargin: 8; rightMargin: 8 }
            clip: true; verticalAlignment: TextInput.AlignVCenter
            echoMode: f.secret ? TextInput.Password : TextInput.Normal
            readOnly: f.readOnly; activeFocusOnTab: true; selectByMouse: true
            color: Theme.ink; selectionColor: Theme.lavender; selectedTextColor: Theme.lavenderInk
            font { family: f.secret ? Theme.font : Theme.mono; pixelSize: 12 }
            onTextChanged: if (!f.area) f.text = text
            onAccepted: f.accepted()
        }
        Flickable {
            id: fl
            visible: f.area
            anchors { fill: parent; margins: 7 }
            clip: true; contentWidth: width; contentHeight: ed.height; boundsBehavior: Flickable.StopAtBounds
            TextEdit {
                id: ed
                enabled: f.area
                width: fl.width; height: Math.max(fl.height, implicitHeight)
                wrapMode: TextEdit.Wrap; textFormat: TextEdit.PlainText
                readOnly: f.readOnly; selectByMouse: true; activeFocusOnTab: true
                color: Theme.ink; selectionColor: Theme.lavender; selectedTextColor: Theme.lavenderInk
                font { family: Theme.mono; pixelSize: 11 }
                onTextChanged: if (f.area) f.text = text
                onCursorRectangleChanged: {
                    if (!activeFocus) return
                    const c = cursorRectangle
                    if (c.y < fl.contentY) fl.contentY = c.y
                    else if (c.y + c.height > fl.contentY + fl.height) fl.contentY = c.y + c.height - fl.height
                }
                // Tab moves to the next box instead of typing a tab
                Keys.onTabPressed: nextItemInFocusChain(true).forceActiveFocus()
                Keys.onBacktabPressed: nextItemInFocusChain(false).forceActiveFocus()
            }
        }
        Text {
            visible: f.text === "" && f.hint !== ""
            anchors { left: parent.left; right: parent.right; margins: 8; top: f.area ? parent.top : undefined; verticalCenter: f.area ? undefined : parent.verticalCenter }
            text: f.hint; elide: Text.ElideRight
            color: Theme.subInk; font { family: Theme.font; pixelSize: 11 }
        }
    }
}

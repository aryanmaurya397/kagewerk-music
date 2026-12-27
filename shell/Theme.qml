pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Colours and fonts. Change them here, or put a colors.json made by matugen at ~/.cache/minima/colors.json.
Singleton {
    id: t
    readonly property string font: "Space Grotesk"
    readonly property string mono: "JetBrainsMono Nerd Font"

    // "auto" is dark from 19:00 to 07:00. Or set "dark" / "light".
    property string mode: "auto"
    readonly property bool dark: mode === "dark" || (mode === "auto" && (clock.hours >= 19 || clock.hours < 7))
    SystemClock { id: clock; precision: SystemClock.Minutes }

    property var img: null
    function m(name, fallback) { const c = img && img[dark ? "dark" : "light"]; return c && c[name] || fallback }

    readonly property color panel:       m("surface_container_low", dark ? "#0f2e3c" : "#f3f3e6")
    readonly property color ink:         m("on_surface", dark ? "#f3f3e6" : "#13203b")
    readonly property color subInk:      Qt.rgba(ink.r, ink.g, ink.b, 0.6)
    readonly property color navy:        m("primary", dark ? "#f3f3e6" : "#13203b")
    readonly property color navyInk:     m("on_primary", dark ? "#13203b" : "#f3f3e6")
    readonly property color orange:      m("tertiary", "#ff5a14")
    readonly property color orangeInk:   m("on_tertiary", "#13203b")
    readonly property color lavender:    m("primary_fixed_dim", "#a6a3ff")
    readonly property color lavenderInk: m("on_primary_fixed", "#13203b")
    readonly property color red:         m("error", "#ff3b2f")

    property string openPanel: ""
    function toggle(name) { openPanel = openPanel === name ? "" : name }
    function close() { openPanel = "" }

    FileView {
        path: Quickshell.env("HOME") + "/.cache/minima/colors.json"
        watchChanges: true; printErrors: false
        onFileChanged: reload()
        onLoaded: { try { t.img = JSON.parse(text()) } catch (e) {} }
    }
}

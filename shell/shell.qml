import QtQuick
import Quickshell
import Quickshell.Io

// Kagewerk Music on its own, without the Minima bar.
//   qs -c kagewerk-music ipc call music toggle | playpause | next | prev
ShellRoot {
    MusicPanel {}
    IpcHandler {
        target: "music"
        function toggle(): void { Theme.toggle("music") }
        function playpause(): void { Music.toggle() }
        function next(): void { Music.next() }
        function prev(): void { Music.prev() }
    }
}

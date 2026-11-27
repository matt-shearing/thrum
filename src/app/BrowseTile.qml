import QtQuick

// One picture tile in the Artists & Albums view: an artist (round), an
// album or a genre (square), with a name and a line under it.
// Click opens it; double-click plays it; right-click asks for the menu.
Item {
    id: tile
    // "artist", "album" or "genre".
    property string kind: "album"
    property string name: ""
    property string detail: ""
    // Where the picture comes from: an artist photo (library.browse.photo()),
    // else an album's cover, else a track's.
    property string photo: ""
    property var coverAlbum: 0
    property var coverTrack: 0
    property bool chosen: false
    // A picture from elsewhere (a Spotify album's cover), used as it is.
    property string picture: ""
    // A small label on the picture's corner ("Spotify").
    property string badge: ""
    property int side: 160
    signal clicked()
    signal doubleClicked()
    signal menuRequested(real x, real y)

    implicitWidth: side + 16
    implicitHeight: side + 58

    readonly property bool round: kind === "artist"
    readonly property int pictureSize: side <= 130 ? 128 : 256
    readonly property string coverSource: {
        if (tile.picture !== "") return tile.picture
        const r = tile.round ? "&r=" + Math.round(tile.pictureSize / 2) : ""
        if (tile.photo !== "") return tile.photo + "/" + tile.pictureSize + "?v=0" + r
        if (tile.coverAlbum > 0) return "image://thrum-art/album/" + tile.coverAlbum + "/" + tile.pictureSize + "?v=" + library.revision + r
        if (tile.coverTrack > 0) return "image://thrum-art/track/" + tile.coverTrack + "/" + tile.pictureSize + "?v=" + library.revision + r
        return ""
    }

    Rectangle {
        anchors.fill: parent
        radius: Math.min(6, theme.radius)
        color: tile.chosen ? Qt.alpha(theme.listSelection, 0.7)
             : hover.hovered ? Qt.alpha(theme.listSelection, 0.3) : "transparent"
    }
    HoverHandler { id: hover; cursorShape: Qt.PointingHandCursor }

    Rectangle {
        id: frame
        x: 8; y: 8
        width: tile.side
        height: tile.side
        radius: tile.round ? width / 2 : Math.min(4, theme.radius)
        color: tile.kind === "genre" ? Qt.alpha(theme.accent, 0.22) : theme.c.darker_background
        border.width: tile.round ? 0 : 1
        border.color: theme.c.lighter_background
        clip: !tile.round
        // No picture: the first letter (under a round picture, which is
        // see-through when there is none).
        Text {
            anchors.centerIn: parent
            visible: tile.kind !== "genre" && (tile.round || picture.status !== Image.Ready)
            text: tile.name !== "" ? tile.name.charAt(0).toUpperCase() : "?"
            font.pixelSize: Math.round(frame.width / 3)
            font.bold: true
            color: theme.c.lighter_background
        }
        Image {
            id: picture
            anchors.fill: parent
            anchors.margins: tile.round ? 0 : 1
            asynchronous: true
            fillMode: Image.PreserveAspectCrop
            sourceSize: Qt.size(tile.pictureSize, tile.pictureSize)
            source: tile.coverSource
            opacity: tile.kind === "genre" ? 0.35 : 1
        }
        // Where it comes from, when that isn't the library.
        Rectangle {
            visible: tile.badge !== ""
            anchors { right: parent.right; bottom: parent.bottom; margins: 6 }
            width: badgeLabel.implicitWidth + 12
            height: 18
            radius: 9
            color: "#1db954"
            Text {
                id: badgeLabel
                anchors.centerIn: parent
                text: tile.badge
                font.pixelSize: 10
                font.bold: true
                color: "#0b0b0b"
            }
        }
        // A genre's name sits on its picture.
        Text {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 10 }
            visible: tile.kind === "genre"
            text: tile.name
            wrapMode: Text.Wrap
            maximumLineCount: 3
            elide: Text.ElideRight
            font.pixelSize: Math.max(14, Math.round(frame.width / 8))
            font.bold: true
            color: theme.c.bright_foreground
        }
    }
    Text {
        anchors { left: frame.left; right: frame.right; top: frame.bottom; topMargin: 7 }
        horizontalAlignment: tile.round ? Text.AlignHCenter : Text.AlignLeft
        text: tile.kind === "genre" ? "" : tile.name !== "" ? tile.name : qsTr("Unknown artist")
        elide: Text.ElideRight
        font.pixelSize: 13
        font.bold: true
        color: tile.chosen ? theme.c.bright_foreground : theme.c.foreground
    }
    Text {
        anchors { left: frame.left; right: frame.right; top: frame.bottom; topMargin: tile.kind === "genre" ? 7 : 26 }
        horizontalAlignment: tile.round ? Text.AlignHCenter : Text.AlignLeft
        text: tile.detail
        elide: Text.ElideRight
        font.pixelSize: 11
        color: theme.c.muted
    }

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: (mouse) => {
            if (mouse.button === Qt.RightButton) tile.menuRequested(mouse.x, mouse.y)
            else tile.clicked()
        }
        onDoubleClicked: (mouse) => { if (mouse.button === Qt.LeftButton) tile.doubleClicked() }
    }
}

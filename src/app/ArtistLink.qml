import QtQuick

// An artist's name that opens the artist's page in Artists & Albums when
// clicked, wherever it shows. It underlines on hover like a web link; a
// joined credit ("Neon Coast; Lia") opens the first name the library knows.
Text {
    id: link
    // The name to look up; the text shown defaults to it.
    property string artist: text
    // Off for names that can't be in the library (a radio song, Spotify).
    property bool linked: artist.trim() !== ""
    signal opened()

    font.underline: linked && hover.hovered
    // Only the name itself is the link, not the room beside it.
    Item {
        readonly property real w: Math.min(link.contentWidth, link.width - link.leftPadding - link.rightPadding)
        x: link.horizontalAlignment === Text.AlignHCenter ? (link.width - w) / 2
         : link.horizontalAlignment === Text.AlignRight ? link.width - link.rightPadding - w : link.leftPadding
        width: w
        height: link.height
        HoverHandler {
            id: hover
            enabled: link.linked
            cursorShape: Qt.PointingHandCursor
        }
        TapHandler {
            enabled: link.linked
            gesturePolicy: TapHandler.ReleaseWithinBounds
            onTapped: if (library.browse.openArtist(link.artist)) link.opened()
        }
        TapHandler {
            enabled: link.linked
            acceptedButtons: Qt.RightButton
            onTapped: library.browse.showArtistMenu(link.artist)
        }
    }
}

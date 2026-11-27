import QtQuick

// The artist's part of a longer line ("3. Neon Coast - Midnight Highway")
// as a link to the artist's page: an invisible strip over just those
// letters, underlined on hover. host is the Text it lies over; put the span
// inside the host, or beside it (same parent) where a MouseArea over the
// host would take the clicks first. prefix is the text before the artist.
Item {
    id: span
    property Text host: parent
    property string prefix: ""
    property string artist: ""
    property bool linked: artist.trim() !== ""
    signal opened()

    readonly property bool inside: host === parent
    readonly property real start: host.leftPadding + before.advanceWidth
    // Where the host sits in the span's parent (it may be deeper, in a row).
    readonly property point origin: {
        if (inside || !parent) return Qt.point(0, 0)
        host.x; host.y; host.width; host.height; parent.width; parent.height
        return host.mapToItem(parent, 0, 0)
    }
    x: origin.x + start
    y: origin.y
    width: Math.max(0, Math.min(name.advanceWidth, host.width - host.rightPadding - start))
    height: host.height
    visible: linked && host.visible && width > 0

    TextMetrics { id: before; font: span.host.font; text: span.prefix }
    TextMetrics { id: name; font: span.host.font; text: span.artist }

    Rectangle {
        visible: hover.hovered
        width: parent.width
        height: 1
        y: Math.round((parent.height + span.host.font.pixelSize) / 2)
        color: span.host.color
    }
    HoverHandler { id: hover; cursorShape: Qt.PointingHandCursor }
    TapHandler {
        gesturePolicy: TapHandler.ReleaseWithinBounds
        onTapped: if (library.browse.openArtist(span.artist)) span.opened()
    }
    TapHandler {
        acceptedButtons: Qt.RightButton
        onTapped: library.browse.showArtistMenu(span.artist)
    }
}

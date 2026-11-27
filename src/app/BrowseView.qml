import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

// Artists & Albums: the library as pictures, the way a streaming app shows
// it. The home page is a grid of artists, albums or genres (Artists, Albums,
// Genres across the top), sorted and filtered; a tile opens its page:
//
//   artist  photo, Play / Shuffle / Play next / Add, Most played, Albums,
//           Tracks with no album, Appears on
//   album   cover, Play / Shuffle..., the tracks (double-click plays from one)
//   genre   Play / Shuffle..., its artists and albums
//
// Back (the button, Backspace, Alt+Left or the mouse's back button) returns
// to the page before. In the library window the window's own history does
// that instead (sharedHistory), so Back and Forward cross between this view
// and the rest of the library. The window's search box filters the home grid.
FocusScope {
    id: view
    objectName: "browseView"
    // The search box's text, from the window.
    property string filterText: ""
    signal leave()
    // Show these tracks in the library's track list (leaves this view).
    signal showInList(string kind, var value)
    // The window keeps the history: back() asks it to go back.
    property bool sharedHistory: false
    signal backRequested()

    // The pages, oldest first; the last one shows.
    property var stack: [{ kind: "home" }]
    readonly property var page: stack[stack.length - 1]
    property string tab: "artists"
    property string artistSort: "name"
    property string albumSort: "name"
    property string genreSort: "tracks"
    // Tile size, from the zoom buttons.
    property int tileSide: 150

    function open(p) { stack = stack.concat([p]); pageFlick.contentY = 0; focusPage() }
    function back() {
        if (sharedHistory) backRequested()
        else if (stack.length > 1) { stack = stack.slice(0, -1); focusPage() }
    }
    // A page from the window's history, with the pages under it.
    function restore(pages, t) { tab = t; stack = pages; pageFlick.contentY = 0; focusPage() }
    function home() { stack = [{ kind: "home" }]; focusPage() }
    function showTab(t) { tab = t; home() }
    function openArtist(name) { open({ kind: "artist", name: name }) }
    function openAlbum(id) { if (id > 0) open({ kind: "album", id: id }) }
    function openGenre(name) { open({ kind: "genre", name: name }) }
    function openDecade(start) { open({ kind: "decade", decade: start }) }
    function focusPage() { if (page.kind === "home") grid.forceActiveFocus(); else pageFlick.forceActiveFocus() }
    function focusList() { focusPage() }
    // Covers that were never made are made in the background, so tiles fill in.
    onVisibleChanged: if (visible) library.prefetchArtwork()

    // Everything reads again when the library changes or the scope does.
    readonly property int dataVersion: library.revision + (library.browse.includeSpoken ? 100000000 : 0)

    function hours(ms) {
        const minutes = Math.round(ms / 60000)
        if (minutes < 60) return qsTr("%n min", "", minutes)
        const h = Math.floor(minutes / 60), m = minutes % 60
        return m > 0 ? qsTr("%1 hr %2 min").arg(h).arg(m) : qsTr("%n hr", "", h)
    }
    function clock(ms) {
        const s = Math.round(ms / 1000)
        return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0")
    }
    function idsOf(rows) { return rows.map(r => r.id) }
    function artistDetail(a) {
        const parts = []
        if (a.albums > 0) parts.push(qsTr("%n albums", "", a.albums))
        parts.push(qsTr("%n tracks", "", a.tracks))
        return parts.join("  ·  ")
    }
    function albumDetail(a, withArtist) {
        const parts = []
        if (withArtist && a.artist !== "") parts.push(a.artist)
        if (a.year > 0) parts.push(a.year)
        if (!withArtist) parts.push(qsTr("%n tracks", "", a.tracks))
        return parts.join("  ·  ")
    }

    // ---- The home grid's rows ---------------------------------------------
    readonly property var homeRows: {
        if (!visible || page.kind !== "home" || tab === "home") return []
        dataVersion
        const rows = tab === "artists" ? library.browse.artists(artistSort)
                   : tab === "albums" ? library.browse.albums(albumSort)
                   : tab === "years" ? library.browse.decades().map(d => Object.assign(d, { name: d.decade + "s",
                                                                                           artists: d.albums }))
                   : library.browse.genres(genreSort)
        const f = filterText.trim().toLowerCase()
        if (f === "") return rows
        return rows.filter(r => (r.name !== undefined ? r.name : r.title + " " + r.artist).toLowerCase().indexOf(f) >= 0)
    }
    readonly property string sortKey: tab === "artists" ? artistSort : tab === "albums" ? albumSort : genreSort
    // The A–Z rail: the letters present, when the grid is by name.
    readonly property bool byName: (tab === "artists" || tab === "albums" || tab === "genres")
                                   && (sortKey === "name" || (tab === "albums" && sortKey === "artist"))
    // The Home tab's shelves, and the artists spelt more than one way.
    readonly property var homeData: visible && page.kind === "home" && tab === "home" ? (dataVersion, library.browse.home()) : ({})
    readonly property var duplicates: visible && page.kind === "home" && tab === "artists" ? (dataVersion, library.browse.duplicateArtists()) : []
    function letterOf(row) {
        const s = (tab === "albums" ? (albumSort === "artist" ? row.artist : row.title) : row.name) || ""
        const c = s.charAt(0).toUpperCase()
        return c >= "A" && c <= "Z" ? c : "#"
    }
    readonly property var letters: {
        if (!byName) return []
        const seen = []
        for (const r of homeRows) { const l = letterOf(r); if (seen.indexOf(l) < 0) seen.push(l) }
        return seen
    }
    function jumpTo(letter) {
        for (let i = 0; i < homeRows.length; ++i)
            if (letterOf(homeRows[i]) === letter) {
                grid.currentIndex = i
                grid.positionViewAtIndex(i, GridView.Beginning)
                return
            }
    }

    // ---- The page's data ----------------------------------------------------
    readonly property var pageData: {
        if (!visible) return ({})
        dataVersion
        if (page.kind === "artist") return library.browse.artist(page.name)
        if (page.kind === "album") return library.browse.album(page.id)
        if (page.kind === "genre") return library.browse.genre(page.name)
        if (page.kind === "decade") return library.browse.decade(page.decade)
        return ({})
    }
    // ---- Spotify's side of an artist page ----------------------------------
    // Spotify's popular tracks and albums for the same artist, under the
    // library's own. A popular track you have plays your copy and shows its
    // format; the rest are marked Spotify. Albums you have are left out of
    // Spotify's list.
    readonly property bool spotifyOn: spotify.enabled && spotify.canBrowse
    Binding { target: library.browse; property: "spotifyArtists"; value: view.spotifyOn }
    readonly property string spotifyArtist: visible && page.kind === "artist" && spotifyOn
                                            ? (pageData.name || page.name || "") : ""
    onSpotifyArtistChanged: if (spotifyArtist !== "") spotify.lookUpArtist(spotifyArtist)
    readonly property bool spotifyLoading: spotifyArtist !== "" && spotify.artistLookupState === "loading"
    // Titles compared loosely: "Paper In Fire (Remastered 2005)" is "paperinfire".
    function loose(s) {
        return String(s || "").toLowerCase()
            .replace(/\s*[\(\[][^\)\]]*[\)\]]/g, "")
            .replace(/\s+-\s+.*(remaster|live|version|edit|mono|stereo|mix).*$/, "")
            .replace(/^the\s+/, "")
            .replace(/[^\p{L}\p{N}]/gu, "")
    }
    readonly property var spotifyRows: {
        if (spotifyArtist === "" || spotify.artistLookupState !== "found"
            || spotify.artistLookupName !== spotifyArtist) return []
        spotify.artRevision
        const out = []
        for (let i = 0; i < spotify.artistResults.count; ++i) {
            const m = spotify.artistResults.get(i)
            m.row = i
            out.push(m)
        }
        return out
    }
    readonly property var localByTitle: {
        const map = {}
        for (const t of (pageData.allTracks || [])) {
            const k = loose(t.title)
            if (k !== "" && map[k] === undefined) map[k] = t
        }
        return map
    }
    readonly property var popularMerged: spotifyRows.filter(m => m.kind === "track").slice(0, 10)
        .map(m => ({ spotify: m, local: localByTitle[loose(m.name)] || null }))
    readonly property var spotifyAlbums: {
        const have = {}
        for (const a of (pageData.albumList || []).concat(pageData.appearsOn || [])) have[loose(a.title)] = true
        return spotifyRows.filter(m => m.kind === "album" && !have[loose(m.name)])
    }
    readonly property bool hasLocal: (pageData.tracks || 0) > 0
    readonly property var similar: visible && page.kind === "artist" && hasLocal
                                   ? (dataVersion, library.browse.similarArtists(pageData.name || "", 12)) : []
    readonly property var moreByArtist: visible && page.kind === "album" && (pageData.artist || "") !== ""
        ? (library.browse.artist(pageData.artist).albumList || []).filter(a => a.id !== page.id) : []
    // The artist page's albums: the library's (newest first), then Spotify's
    // that aren't here.
    readonly property var allAlbums: (pageData.albumList || []).map(a => ({ local: true, a: a }))
        .concat(spotifyAlbums.map(a => ({ local: false, a: a })))
    property bool albumsExpanded: false
    onPageChanged: albumsExpanded = false
    function playPopular(index) {
        const r = popularMerged[index]
        if (!r) return
        if (r.local) {
            // Your copies, from this one on.
            const ids = popularMerged.filter(x => x.local).map(x => x.local.id)
            library.playTrackIds(ids, ids.indexOf(r.local.id), false)
        } else {
            spotify.playArtistRow(r.spotify.row)
        }
    }

    function pageTrackIds() {
        if (page.kind === "artist") return library.browse.artistTrackIds(page.name)
        if (page.kind === "genre") return library.browse.genreTrackIds(page.name)
        if (page.kind === "decade") return library.browse.decadeTrackIds(page.decade)
        if (page.kind === "album") return idsOf(pageData.tracks || [])
        return []
    }

    Keys.onPressed: (event) => {
        if ((event.key === Qt.Key_Backspace || event.key === Qt.Key_Escape
             || (event.key === Qt.Key_Left && (event.modifiers & Qt.AltModifier))) && stack.length > 1) {
            back()
            event.accepted = true
        }
    }
    MouseArea {
        anchors.fill: parent
        enabled: !view.sharedHistory
        acceptedButtons: Qt.BackButton
        onClicked: view.back()
    }

    Rectangle { anchors.fill: parent; color: theme.c.background }

    // Photos are looked up on the web only while "Look things up online" is on.
    Binding { target: library.browse; property: "lookups"; value: appearance.layout.onlineInfo }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // Back, the tabs, the sort and the scope.
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 10
            Layout.rightMargin: 10
            Layout.topMargin: 8
            Layout.bottomMargin: 6
            spacing: 6

            Button {
                objectName: "browseBack"
                visible: !view.sharedHistory && view.stack.length > 1
                text: "‹  " + qsTr("Back")
                flat: true
                font.pixelSize: 13
                implicitHeight: 34; topInset: 0; bottomInset: 0
                ToolTip.visible: hovered
                ToolTip.delay: 600
                ToolTip.text: qsTr("Back (Backspace)")
                onClicked: view.back()
            }
            Repeater {
                model: [
                    { id: "home", label: qsTr("Home") },
                    { id: "artists", label: qsTr("Artists") },
                    { id: "albums", label: qsTr("Albums") },
                    { id: "genres", label: qsTr("Genres") },
                    { id: "years", label: qsTr("Years") }
                ]
                Button {
                    required property var modelData
                    objectName: "browseTab_" + modelData.id
                    text: modelData.label
                    flat: true
                    font.pixelSize: 13
                    implicitHeight: 34; topInset: 0; bottomInset: 0
                    leftPadding: 14; rightPadding: 14
                    readonly property bool on: view.tab === modelData.id && view.page.kind === "home"
                    background: Rectangle {
                        radius: height / 2
                        color: parent.on ? Qt.alpha(theme.accent, 0.2)
                             : parent.hovered ? Qt.alpha(theme.c.selection, 0.5) : "transparent"
                        border.width: 1
                        border.color: parent.on ? Qt.alpha(theme.accent, 0.8) : Qt.alpha(theme.c.foreground, 0.25)
                    }
                    onClicked: view.showTab(modelData.id)
                }
            }
            Item { Layout.fillWidth: true }

            Text {
                visible: view.page.kind === "home" && view.tab !== "home" && view.tab !== "years"
                text: qsTr("Sort")
                font.pixelSize: 12
                color: theme.c.light_foreground
            }
            ComboBox {
                id: sortBox
                objectName: "browseSort"
                visible: view.page.kind === "home" && view.tab !== "home" && view.tab !== "years"
                implicitHeight: 34; topInset: 0; bottomInset: 0
                font.pixelSize: 12
                Layout.preferredWidth: 170
                textRole: "label"
                valueRole: "id"
                model: view.tab === "artists" ? [
                    { id: "name", label: qsTr("Name") },
                    { id: "tracks", label: qsTr("Most tracks") },
                    { id: "plays", label: qsTr("Most played") },
                    { id: "played", label: qsTr("Recently played") },
                    { id: "added", label: qsTr("Recently added") }
                ] : view.tab === "albums" ? [
                    { id: "name", label: qsTr("Title") },
                    { id: "artist", label: qsTr("Artist") },
                    { id: "year", label: qsTr("Year, newest first") },
                    { id: "plays", label: qsTr("Most played") },
                    { id: "added", label: qsTr("Recently added") }
                ] : [
                    { id: "tracks", label: qsTr("Most tracks") },
                    { id: "name", label: qsTr("Name") }
                ]
                currentIndex: Math.max(0, indexOfValue(view.sortKey))
                onActivated: {
                    if (view.tab === "artists") view.artistSort = currentValue
                    else if (view.tab === "albums") view.albumSort = currentValue
                    else view.genreSort = currentValue
                }
            }
            CheckBox {
                objectName: "browseSpoken"
                text: qsTr("Podcasts and talks")
                font.pixelSize: 12
                checked: library.browse.includeSpoken
                onToggled: library.browse.includeSpoken = checked
                ToolTip.visible: hovered
                ToolTip.delay: 600
                ToolTip.text: qsTr("Include podcasts, sermons and talks, not just music")
            }
            Button {
                visible: view.page.kind === "home"
                text: "−"
                flat: true
                font.pixelSize: 15
                implicitWidth: 34; implicitHeight: 34; topInset: 0; bottomInset: 0
                ToolTip.visible: hovered; ToolTip.delay: 600; ToolTip.text: qsTr("Smaller pictures")
                onClicked: view.tileSide = Math.max(100, view.tileSide - 25)
            }
            Button {
                visible: view.page.kind === "home"
                text: "+"
                flat: true
                font.pixelSize: 15
                implicitWidth: 34; implicitHeight: 34; topInset: 0; bottomInset: 0
                ToolTip.visible: hovered; ToolTip.delay: 600; ToolTip.text: qsTr("Bigger pictures")
                onClicked: view.tileSide = Math.min(275, view.tileSide + 25)
            }
        }
        Rectangle { Layout.fillWidth: true; height: 1; color: theme.c.lighter_background }

        // ---- The Home tab: shelves ----
        Flickable {
            id: shelves
            objectName: "browseHome"
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: view.page.kind === "home" && view.tab === "home"
            clip: true
            contentWidth: width
            contentHeight: shelfColumn.implicitHeight + 30
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
            ColumnLayout {
                id: shelfColumn
                x: 20; y: 14
                width: shelves.width - 40
                spacing: 6
                Shelf { title: qsTr("Recently added"); rows: view.homeData.recentlyAdded || [] }
                Shelf { title: qsTr("Jump back in"); rows: view.homeData.recentlyPlayed || [] }
                Shelf { title: qsTr("Your top artists"); rows: view.homeData.topArtists || []; artists: true }
                Shelf { title: qsTr("Rediscover: loved once, not played in six months"); rows: view.homeData.rediscover || [] }
                Shelf { title: qsTr("Never played"); rows: view.homeData.neverPlayed || [] }
                Shelf { title: qsTr("Something different"); rows: view.homeData.random || [] }
            }
        }

        // ---- Artists spelt more than one way: a note over the Artists grid ----
        Rectangle {
            Layout.fillWidth: true
            Layout.leftMargin: 12
            Layout.rightMargin: 12
            Layout.topMargin: 8
            visible: view.page.kind === "home" && view.tab === "artists" && view.duplicates.length > 0
                     && view.filterText.trim() === ""
            implicitHeight: dupRow.implicitHeight + 16
            radius: Math.min(4, theme.radius)
            color: theme.c.dark_background
            border.width: 1
            border.color: theme.c.lighter_background
            RowLayout {
                id: dupRow
                anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 12; rightMargin: 8 }
                spacing: 10
                Text {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    font.pixelSize: 13
                    color: theme.c.foreground
                    text: {
                        const first = view.duplicates[0] ? view.duplicates[0].names.map(n => n.name).join(" / ") : ""
                        return qsTr("%n artists are spelt more than one way, such as %1.", "", view.duplicates.length).arg(first)
                    }
                }
                Button {
                    objectName: "browseReviewDuplicates"
                    text: qsTr("Review and merge…")
                    font.pixelSize: 12
                    onClicked: mergePopup.open()
                }
            }
        }

        // ---- The grid, and the A–Z rail ----
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: view.page.kind === "home" && view.tab !== "home"
            spacing: 0

            GridView {
                id: grid
                objectName: "browseGrid"
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.leftMargin: 8
                Layout.topMargin: 6
                clip: true
                focus: view.page.kind === "home"
                model: view.homeRows
                reuseItems: true
                cacheBuffer: 600
                boundsBehavior: Flickable.StopAtBounds
                keyNavigationEnabled: true
                highlightMoveDuration: 0
                readonly property int columns: Math.max(1, Math.floor((width - 4) / (view.tileSide + 16)))
                cellWidth: Math.floor((width - 4) / columns)
                cellHeight: (cellWidth - 16) + 58 + 6
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                function activate(row) {
                    if (!row) return
                    if (view.tab === "artists") view.openArtist(row.name)
                    else if (view.tab === "albums") view.openAlbum(row.id)
                    else if (view.tab === "years") view.openDecade(row.decade)
                    else view.openGenre(row.name)
                }
                function play(row, how) {
                    if (!row) return
                    const ids = view.tab === "artists" ? library.browse.artistTrackIds(row.name)
                              : view.tab === "albums" ? library.albumTrackIds(row.id)
                              : view.tab === "years" ? library.browse.decadeTrackIds(row.decade)
                              : library.browse.genreTrackIds(row.name)
                    if (how === "next") library.queueTrackIds(ids)
                    else if (how === "add") library.appendTrackIds(ids)
                    else library.playTrackIds(ids, 0, how === "shuffle")
                }
                Keys.onPressed: (event) => {
                    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                        const row = view.homeRows[currentIndex]
                        if (event.modifiers & Qt.ControlModifier) play(row, "play"); else activate(row)
                        event.accepted = true
                    } else if (event.key === Qt.Key_Left && currentIndex % columns === 0) {
                        view.leave()
                        event.accepted = true
                    }
                }

                delegate: Item {
                    id: cell
                    required property int index
                    required property var modelData
                    width: grid.cellWidth
                    height: grid.cellHeight
                    BrowseTile {
                        anchors.horizontalCenter: parent.horizontalCenter
                        side: grid.cellWidth - 16 - 8
                        width: side + 16
                        height: side + 58
                        kind: view.tab === "artists" ? "artist" : view.tab === "albums" ? "album" : "genre"
                        objectName: view.tab === "years" ? "decadeTile" : ""
                        name: view.tab === "albums" ? cell.modelData.title : cell.modelData.name
                        detail: view.tab === "artists" ? view.artistDetail(cell.modelData)
                              : view.tab === "albums" ? view.albumDetail(cell.modelData, true)
                              : view.tab === "years" ? qsTr("%n albums", "", cell.modelData.albums) + "  ·  " + qsTr("%n tracks", "", cell.modelData.tracks)
                              : qsTr("%n tracks", "", cell.modelData.tracks) + "  ·  " + qsTr("%n artists", "", cell.modelData.artists)
                        photo: view.tab === "artists" ? (library.browse.photoRevision, library.browse.photo(cell.modelData.name)) : ""
                        coverAlbum: view.tab === "albums" ? cell.modelData.id : (cell.modelData.coverAlbum || 0)
                        coverTrack: cell.modelData.coverTrack || 0
                        chosen: grid.currentIndex === cell.index && grid.activeFocus
                        onClicked: { grid.currentIndex = cell.index; grid.activate(cell.modelData) }
                        onDoubleClicked: grid.play(cell.modelData, "play")
                        onMenuRequested: (x, y) => {
                            grid.currentIndex = cell.index
                            tileMenu.row = cell.modelData
                            tileMenu.popup()
                        }
                    }
                }
            }

            // A–Z: jumps to the first tile under a letter.
            Column {
                Layout.alignment: Qt.AlignTop
                Layout.topMargin: 10
                Layout.rightMargin: 4
                visible: view.letters.length > 1
                spacing: 0
                Repeater {
                    model: view.letters
                    Text {
                        required property string modelData
                        width: 22
                        height: Math.max(14, Math.min(20, (grid.height - 20) / Math.max(1, view.letters.length)))
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        text: modelData
                        font.pixelSize: 11
                        font.bold: letterHover.hovered
                        color: letterHover.hovered ? theme.accent : theme.c.light_foreground
                        HoverHandler { id: letterHover; cursorShape: Qt.PointingHandCursor }
                        TapHandler { onTapped: view.jumpTo(modelData) }
                    }
                }
            }
        }
        Text {
            Layout.fillWidth: true
            Layout.margins: 30
            visible: view.page.kind === "home" && view.tab !== "home" && view.homeRows.length === 0
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            text: view.filterText.trim() !== "" ? qsTr("Nothing matches “%1”.").arg(view.filterText.trim())
                : qsTr("Nothing here yet. Add a folder with your music to the library.")
            font.pixelSize: 13
            color: theme.c.muted
        }

        // ---- A page: artist, album or genre ----
        Flickable {
            id: pageFlick
            objectName: "browsePage"
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: view.page.kind !== "home"
            clip: true
            focus: view.page.kind !== "home"
            contentWidth: width
            contentHeight: pageColumn.implicitHeight + 40
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
            Keys.onPressed: (event) => {
                if (event.key === Qt.Key_Down) { pageFlick.contentY = Math.min(Math.max(0, contentHeight - height), contentY + 60); event.accepted = true }
                else if (event.key === Qt.Key_Up) { pageFlick.contentY = Math.max(0, contentY - 60); event.accepted = true }
                else if (event.key === Qt.Key_PageDown) { pageFlick.contentY = Math.min(Math.max(0, contentHeight - height), contentY + height * 0.9); event.accepted = true }
                else if (event.key === Qt.Key_PageUp) { pageFlick.contentY = Math.max(0, contentY - height * 0.9); event.accepted = true }
                else if (event.key === Qt.Key_Home) { pageFlick.contentY = 0; event.accepted = true }
                else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) { pagePlay(false); event.accepted = true }
            }

            ColumnLayout {
                id: pageColumn
                x: 24
                y: 20
                width: pageFlick.width - 48
                spacing: 14

                // The header: picture, what it is, its name, the counts.
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 22
                    Rectangle {
                        id: headerFrame
                        readonly property bool round: view.page.kind === "artist"
                        readonly property string photo: round ? (library.browse.photoRevision, library.browse.photo(view.pageData.name || "", true)) : ""
                        width: 190; height: 190
                        radius: round ? width / 2 : Math.min(4, theme.radius)
                        color: view.page.kind === "genre" || view.page.kind === "decade" ? Qt.alpha(theme.accent, 0.25) : theme.c.darker_background
                        Text {
                            anchors.centerIn: parent
                            text: (view.pageData.name || view.pageData.title || "?").charAt(0).toUpperCase()
                            font.pixelSize: 64
                            font.bold: true
                            color: theme.c.lighter_background
                        }
                        Image {
                            anchors.fill: parent
                            asynchronous: true
                            fillMode: Image.PreserveAspectCrop
                            sourceSize: Qt.size(256, 256)
                            source: {
                                const r = headerFrame.round ? "&r=128" : ""
                                if (headerFrame.photo !== "") return headerFrame.photo + "/256?v=0" + r
                                if (view.page.kind === "album") return "image://thrum-art/album/" + view.page.id + "/256?v=" + library.revision
                                const d = view.pageData
                                if (view.page.kind === "decade" && (d.albums || []).length > 0)
                                    return "image://thrum-art/album/" + d.albums[0].id + "/256?v=" + library.revision
                                if (d.coverAlbum > 0) return "image://thrum-art/album/" + d.coverAlbum + "/256?v=" + library.revision + r
                                if (d.coverTrack > 0) return "image://thrum-art/track/" + d.coverTrack + "/256?v=" + library.revision + r
                                return ""
                            }
                            opacity: view.page.kind === "genre" || view.page.kind === "decade" ? 0.35 : 1
                        }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignBottom
                        spacing: 6
                        Text {
                            text: view.page.kind === "artist" ? qsTr("Artist") : view.page.kind === "album" ? qsTr("Album")
                                : view.page.kind === "decade" ? qsTr("Decade") : qsTr("Genre")
                            font.pixelSize: 12
                            font.bold: true
                            color: theme.c.light_foreground
                        }
                        Text {
                            objectName: "browsePageTitle"
                            Layout.fillWidth: true
                            text: view.page.kind === "album" ? (view.pageData.title || "")
                                : view.page.kind === "decade" ? view.page.decade + "s"
                                : (view.pageData.name || "") !== "" ? view.pageData.name : qsTr("Unknown artist")
                            wrapMode: Text.Wrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                            font.pixelSize: 34
                            font.bold: true
                            color: theme.c.bright_foreground
                        }
                        // The album's artist, as a link to the artist.
                        Text {
                            visible: view.page.kind === "album" && (view.pageData.artist || "") !== ""
                            text: view.pageData.artist || ""
                            font.pixelSize: 15
                            font.bold: true
                            font.underline: artistLinkHover.hovered
                            color: theme.c.foreground
                            HoverHandler { id: artistLinkHover; cursorShape: Qt.PointingHandCursor }
                            TapHandler { onTapped: view.openArtist(view.pageData.artist) }
                        }
                        Text {
                            Layout.fillWidth: true
                            wrapMode: Text.Wrap
                            font.pixelSize: 13
                            color: theme.c.light_foreground
                            text: {
                                const d = view.pageData
                                const parts = []
                                if (view.page.kind === "artist" && !view.hasLocal) {
                                    parts.push(view.spotifyLoading ? qsTr("Not in your library. Looking on Spotify…")
                                               : view.spotifyRows.length > 0 ? qsTr("Not in your library: from Spotify")
                                               : qsTr("Not in your library"))
                                } else if (view.page.kind === "artist") {
                                    if (d.albums > 0) parts.push(qsTr("%n albums", "", d.albums))
                                    parts.push(qsTr("%n tracks", "", d.tracks || 0))
                                    if (d.durationMs > 0) parts.push(view.hours(d.durationMs))
                                } else if (view.page.kind === "album") {
                                    if (d.year > 0) parts.push(d.year)
                                    parts.push(qsTr("%n tracks", "", d.trackCount || 0))
                                    if (d.durationMs > 0) parts.push(view.hours(d.durationMs))
                                    if (d.discs > 1) parts.push(qsTr("%n discs", "", d.discs))
                                } else if (view.page.kind === "decade") {
                                    parts.push(qsTr("%n albums", "", (d.albums || []).length))
                                    parts.push(qsTr("%n tracks", "", d.tracks || 0))
                                } else {
                                    parts.push(qsTr("%n artists", "", (d.artists || []).length))
                                    parts.push(qsTr("%n albums", "", (d.albums || []).length))
                                    parts.push(qsTr("%n tracks", "", d.tracks || 0))
                                }
                                return parts.join("  ·  ")
                            }
                        }
                        // The album's genres, each a way to its genre page.
                        Flow {
                            Layout.fillWidth: true
                            spacing: 6
                            visible: view.page.kind === "album"
                            Repeater {
                                model: view.page.kind === "album" ? (view.pageData.genres || []) : []
                                Rectangle {
                                    required property string modelData
                                    height: 24
                                    width: genreLabel.implicitWidth + 20
                                    radius: 12
                                    color: genreHover.hovered ? Qt.alpha(theme.accent, 0.25) : Qt.alpha(theme.c.selection, 0.5)
                                    Text {
                                        id: genreLabel
                                        anchors.centerIn: parent
                                        text: modelData
                                        font.pixelSize: 11
                                        color: theme.c.foreground
                                    }
                                    HoverHandler { id: genreHover; cursorShape: Qt.PointingHandCursor }
                                    TapHandler { onTapped: view.openGenre(modelData) }
                                }
                            }
                        }
                    }
                }

                // What to do with the whole page.
                Flow {
                    Layout.fillWidth: true
                    Layout.topMargin: 4
                    spacing: 8
                    PrimaryButton {
                        objectName: "browsePlay"
                        text: "▶  " + qsTr("Play")
                        onClicked: view.pagePlay(false)
                    }
                    Button {
                        objectName: "browseShuffle"
                        visible: view.page.kind !== "artist" || view.hasLocal
                        text: qsTr("Shuffle")
                        font.pixelSize: 13
                        onClicked: view.pagePlay(true)
                    }
                    Button {
                        objectName: "browseMix"
                        visible: view.page.kind === "artist" && view.hasLocal
                        text: qsTr("Artist mix")
                        font.pixelSize: 13
                        ToolTip.visible: hovered
                        ToolTip.delay: 600
                        ToolTip.text: qsTr("This artist with similar artists from your library, shuffled together")
                        onClicked: library.playTrackIds(library.browse.artistMix(view.pageData.name), 0, false)
                    }
                    Button {
                        text: qsTr("Play next")
                        visible: view.page.kind !== "artist" || view.hasLocal
                        flat: true
                        font.pixelSize: 13
                        onClicked: library.queueTrackIds(view.pageTrackIds())
                    }
                    Button {
                        text: qsTr("Add to Now Playing")
                        visible: view.page.kind !== "artist" || view.hasLocal
                        flat: true
                        font.pixelSize: 13
                        onClicked: library.appendTrackIds(view.pageTrackIds())
                    }
                    Button {
                        text: qsTr("Show in the track list")
                        visible: view.page.kind !== "artist" || view.hasLocal
                        flat: true
                        font.pixelSize: 13
                        ToolTip.visible: hovered
                        ToolTip.delay: 600
                        ToolTip.text: qsTr("Open these tracks in the library's list, to sort, edit tags or organise them")
                        onClicked: view.showInList(view.page.kind, view.page.kind === "album" ? view.page.id : view.page.name)
                    }
                    Button {
                        visible: view.page.kind === "artist" && library.browse.lookups && (view.pageData.name || "") !== ""
                        text: qsTr("Find a photo again")
                        flat: true
                        font.pixelSize: 13
                        onClicked: library.browse.refreshPhoto(view.pageData.name)
                    }
                }

                // ---- Artist: most played ----
                SectionHeading {
                    visible: view.page.kind === "artist" && (view.pageData.popular || []).length > 0
                    text: qsTr("Most played")
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0
                    Repeater {
                        model: view.page.kind === "artist" ? (view.pageData.popular || []).slice(0, 5) : []
                        TrackRow {
                            required property var modelData
                            required property int index
                            Layout.fillWidth: true
                            row: modelData
                            number: index + 1
                            showAlbum: true
                            rows: (view.pageData.popular || []).slice(0, 5)
                        }
                    }
                }

                // ---- Artist: popular on Spotify, your copies first ----
                SectionHeading {
                    visible: view.page.kind === "artist" && (view.popularMerged.length > 0 || view.spotifyLoading)
                    text: qsTr("Popular on Spotify")
                }
                Text {
                    visible: view.page.kind === "artist" && view.spotifyLoading
                    text: qsTr("Looking on Spotify…")
                    font.pixelSize: 12
                    color: theme.c.muted
                }
                Text {
                    visible: view.page.kind === "artist" && view.popularMerged.length > 0
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    text: qsTr("Tracks you have play from your library and show their format; the ones marked Spotify play from Spotify.")
                    font.pixelSize: 12
                    color: theme.c.muted
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0
                    Repeater {
                        model: view.page.kind === "artist" ? view.popularMerged : []
                        SpotifyRow {
                            required property var modelData
                            required property int index
                            Layout.fillWidth: true
                            number: index + 1
                            spotifyItem: modelData.spotify
                            local: modelData.local
                        }
                    }
                }

                // ---- Artist: every album, yours first, then Spotify's ----
                SectionHeading {
                    visible: view.page.kind === "artist" && view.allAlbums.length > 0
                    text: qsTr("Albums")
                }
                Text {
                    visible: view.page.kind === "artist" && view.spotifyAlbums.length > 0
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    text: view.hasLocal ? qsTr("Yours first. The ones marked Spotify aren't in your library; click one to open it in the Spotify view.")
                                        : qsTr("From Spotify. Click one to open it in the Spotify view.")
                    font.pixelSize: 12
                    color: theme.c.muted
                }
                Flow {
                    id: albumFlow
                    Layout.fillWidth: true
                    visible: view.page.kind === "artist"
                    spacing: 4
                    // Two rows unless Show all was pressed.
                    readonly property int perRow: Math.max(1, Math.floor((width + spacing) / (166 + spacing)))
                    readonly property int shown: view.albumsExpanded ? view.allAlbums.length : Math.min(view.allAlbums.length, perRow * 2)
                    Repeater {
                        model: view.page.kind === "artist" ? view.allAlbums.slice(0, albumFlow.shown) : []
                        BrowseTile {
                            required property var modelData
                            kind: "album"
                            side: 150
                            name: modelData.local ? modelData.a.title : modelData.a.name
                            detail: modelData.local ? view.albumDetail(modelData.a, false)
                                                    : (modelData.a.year || "")
                            coverAlbum: modelData.local ? modelData.a.id : 0
                            picture: modelData.local ? "" : (modelData.a.art || "")
                            badge: modelData.local ? "" : qsTr("Spotify")
                            Component.onCompleted: if (!modelData.local) spotify.artistResults.wantArt(modelData.a.row)
                            onClicked: modelData.local ? view.openAlbum(modelData.a.id) : spotify.openArtistRow(modelData.a.row)
                            onDoubleClicked: modelData.local ? library.playAlbum(modelData.a.id) : spotify.playArtistRow(modelData.a.row)
                            onMenuRequested: {
                                if (modelData.local) { tileMenu.row = modelData.a; tileMenu.rowKind = "album"; tileMenu.popup() }
                                else { spotifyTileMenu.row = modelData.a.row; spotifyTileMenu.popup() }
                            }
                        }
                    }
                }
                Button {
                    visible: view.page.kind === "artist" && view.allAlbums.length > albumFlow.perRow * 2
                    flat: true
                    font.pixelSize: 13
                    text: view.albumsExpanded ? qsTr("Show fewer")
                                              : qsTr("Show all %n albums", "", view.allAlbums.length)
                    onClicked: view.albumsExpanded = !view.albumsExpanded
                }

                // ---- Artist: tracks with no album ----
                SectionHeading {
                    visible: view.page.kind === "artist" && (view.pageData.loose || []).length > 0
                    text: qsTr("Tracks with no album")
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0
                    Repeater {
                        model: view.page.kind === "artist" ? (view.pageData.loose || []) : []
                        TrackRow {
                            required property var modelData
                            required property int index
                            Layout.fillWidth: true
                            row: modelData
                            number: index + 1
                            rows: view.pageData.loose || []
                        }
                    }
                }

                // ---- Artist: appears on ----
                SectionHeading {
                    visible: view.page.kind === "artist" && (view.pageData.appearsOn || []).length > 0
                    text: qsTr("Appears on")
                }
                Flow {
                    Layout.fillWidth: true
                    visible: view.page.kind === "artist"
                    spacing: 4
                    Repeater {
                        model: view.page.kind === "artist" ? (view.pageData.appearsOn || []) : []
                        BrowseTile {
                            required property var modelData
                            kind: "album"
                            side: 150
                            name: modelData.title
                            detail: view.albumDetail(modelData, true)
                            coverAlbum: modelData.id
                            onClicked: view.openAlbum(modelData.id)
                            onDoubleClicked: library.playAlbum(modelData.id)
                            onMenuRequested: { tileMenu.row = modelData; tileMenu.rowKind = "album"; tileMenu.popup() }
                        }
                    }
                }

                // ---- Album: its tracks ----
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0
                    Repeater {
                        model: view.page.kind === "album" ? (view.pageData.tracks || []) : []
                        ColumnLayout {
                            id: albumRow
                            required property var modelData
                            required property int index
                            Layout.fillWidth: true
                            spacing: 0
                            readonly property var tracks: view.pageData.tracks || []
                            // "Disc 2" over the first track of each disc, when there are several.
                            Text {
                                visible: view.pageData.discs > 1 && (albumRow.index === 0
                                         || albumRow.tracks[albumRow.index - 1].disc !== albumRow.modelData.disc)
                                Layout.topMargin: albumRow.index === 0 ? 4 : 14
                                Layout.bottomMargin: 4
                                text: qsTr("Disc %1").arg(albumRow.modelData.disc || 1)
                                font.pixelSize: 13
                                font.bold: true
                                color: theme.c.light_foreground
                            }
                            TrackRow {
                                Layout.fillWidth: true
                                row: albumRow.modelData
                                number: albumRow.modelData.trackNo > 0 ? albumRow.modelData.trackNo : albumRow.index + 1
                                showArtist: (albumRow.modelData.artist || "") !== "" && albumRow.modelData.artist.toLowerCase() !== (view.pageData.artist || "").toLowerCase()
                                rows: albumRow.tracks
                            }
                        }
                    }
                }

                // ---- Artist: similar artists in the library ----
                SectionHeading {
                    visible: view.page.kind === "artist" && view.similar.length > 0
                    text: qsTr("Similar in your library")
                }
                Flow {
                    Layout.fillWidth: true
                    visible: view.page.kind === "artist"
                    spacing: 4
                    Repeater {
                        model: view.page.kind === "artist" ? view.similar : []
                        BrowseTile {
                            required property var modelData
                            kind: "artist"
                            side: 120
                            name: modelData.name
                            detail: view.artistDetail(modelData)
                            photo: (library.browse.photoRevision, library.browse.photo(modelData.name))
                            coverAlbum: modelData.coverAlbum
                            coverTrack: modelData.coverTrack
                            onClicked: view.openArtist(modelData.name)
                            onDoubleClicked: library.playTrackIds(library.browse.artistTrackIds(modelData.name), 0, false)
                            onMenuRequested: library.browse.showArtistMenu(modelData.name)
                        }
                    }
                }

                // ---- Album: more by the same artist ----
                SectionHeading {
                    visible: view.page.kind === "album" && view.moreByArtist.length > 0
                    text: qsTr("More by %1").arg(view.pageData.artist || "")
                }
                Flow {
                    Layout.fillWidth: true
                    visible: view.page.kind === "album"
                    spacing: 4
                    Repeater {
                        model: view.page.kind === "album" ? view.moreByArtist : []
                        BrowseTile {
                            required property var modelData
                            kind: "album"
                            side: 130
                            name: modelData.title
                            detail: view.albumDetail(modelData, false)
                            coverAlbum: modelData.id
                            onClicked: view.openAlbum(modelData.id)
                            onDoubleClicked: library.playAlbum(modelData.id)
                            onMenuRequested: { tileMenu.row = modelData; tileMenu.rowKind = "album"; tileMenu.popup() }
                        }
                    }
                }

                // ---- Decade: its albums, newest first ----
                Flow {
                    Layout.fillWidth: true
                    Layout.topMargin: 10
                    visible: view.page.kind === "decade"
                    spacing: 4
                    Repeater {
                        model: view.page.kind === "decade" ? (view.pageData.albums || []) : []
                        BrowseTile {
                            required property var modelData
                            kind: "album"
                            side: 150
                            name: modelData.title
                            detail: view.albumDetail(modelData, true)
                            coverAlbum: modelData.id
                            onClicked: view.openAlbum(modelData.id)
                            onDoubleClicked: library.playAlbum(modelData.id)
                            onMenuRequested: { tileMenu.row = modelData; tileMenu.rowKind = "album"; tileMenu.popup() }
                        }
                    }
                }

                // ---- Genre: artists, then albums ----
                SectionHeading {
                    visible: view.page.kind === "genre" && (view.pageData.artists || []).length > 0
                    text: qsTr("Artists")
                }
                Flow {
                    Layout.fillWidth: true
                    visible: view.page.kind === "genre"
                    spacing: 4
                    Repeater {
                        model: view.page.kind === "genre" ? (view.pageData.artists || []) : []
                        BrowseTile {
                            required property var modelData
                            kind: "artist"
                            side: 130
                            name: modelData.name
                            detail: view.artistDetail(modelData)
                            photo: (library.browse.photoRevision, library.browse.photo(modelData.name))
                            coverAlbum: modelData.coverAlbum
                            coverTrack: modelData.coverTrack
                            onClicked: view.openArtist(modelData.name)
                            onDoubleClicked: library.playTrackIds(library.browse.artistTrackIds(modelData.name), 0, false)
                            onMenuRequested: { tileMenu.row = modelData; tileMenu.rowKind = "artist"; tileMenu.popup() }
                        }
                    }
                }
                SectionHeading {
                    visible: view.page.kind === "genre" && (view.pageData.albums || []).length > 0
                    text: qsTr("Albums")
                }
                Flow {
                    Layout.fillWidth: true
                    visible: view.page.kind === "genre"
                    spacing: 4
                    Repeater {
                        model: view.page.kind === "genre" ? (view.pageData.albums || []) : []
                        BrowseTile {
                            required property var modelData
                            kind: "album"
                            side: 150
                            name: modelData.title
                            detail: view.albumDetail(modelData, true)
                            coverAlbum: modelData.id
                            onClicked: view.openAlbum(modelData.id)
                            onDoubleClicked: library.playAlbum(modelData.id)
                            onMenuRequested: { tileMenu.row = modelData; tileMenu.rowKind = "album"; tileMenu.popup() }
                        }
                    }
                }
            }
        }
    }

    function pagePlay(shuffle) {
        const ids = pageTrackIds()
        if (ids.length > 0) library.playTrackIds(ids, 0, shuffle)
        else if (popularMerged.length > 0) spotify.playArtistRow(popularMerged[0].spotify.row)
    }

    // A row of tiles on the Home tab, scrolling sideways.
    component Shelf: ColumnLayout {
        id: shelf
        property string title: ""
        property var rows: []
        property bool artists: false
        Layout.fillWidth: true
        visible: rows.length > 0
        spacing: 2
        Text {
            Layout.topMargin: 10
            text: shelf.title
            font.pixelSize: 19
            font.bold: true
            color: theme.c.bright_foreground
        }
        ListView {
            Layout.fillWidth: true
            Layout.preferredHeight: 150 + 58 + 8
            orientation: ListView.Horizontal
            clip: true
            spacing: 2
            boundsBehavior: Flickable.StopAtBounds
            model: shelf.rows
            ScrollBar.horizontal: ScrollBar { policy: ScrollBar.AsNeeded }
            delegate: BrowseTile {
                required property var modelData
                kind: shelf.artists ? "artist" : "album"
                side: 150
                name: shelf.artists ? modelData.name : modelData.title
                detail: shelf.artists ? view.artistDetail(modelData) : view.albumDetail(modelData, true)
                photo: shelf.artists ? (library.browse.photoRevision, library.browse.photo(modelData.name)) : ""
                coverAlbum: shelf.artists ? (modelData.coverAlbum || 0) : modelData.id
                coverTrack: modelData.coverTrack || 0
                onClicked: shelf.artists ? view.openArtist(modelData.name) : view.openAlbum(modelData.id)
                onDoubleClicked: shelf.artists ? library.playTrackIds(library.browse.artistTrackIds(modelData.name), 0, false)
                                               : library.playAlbum(modelData.id)
                onMenuRequested: {
                    if (shelf.artists) library.browse.showArtistMenu(modelData.name)
                    else { tileMenu.row = modelData; tileMenu.rowKind = "album"; tileMenu.popup() }
                }
            }
        }
    }

    // Artists spelt more than one way: pick the spelling to keep, and Merge
    // writes it into the files' album artist (and artist) tags.
    Popup {
        id: mergePopup
        objectName: "mergeArtistsPopup"
        parent: Overlay.overlay
        anchors.centerIn: parent
        width: Math.min(720, parent ? parent.width - 80 : 720)
        height: Math.min(560, parent ? parent.height - 80 : 560)
        modal: true
        padding: 18
        background: Rectangle {
            radius: Math.min(8, theme.radius)
            color: theme.c.background
            border.width: 1
            border.color: theme.c.lighter_background
        }
        ColumnLayout {
            anchors.fill: parent
            spacing: 10
            Text {
                text: qsTr("Artists spelt more than one way")
                font.pixelSize: 19
                font.bold: true
                color: theme.c.bright_foreground
            }
            Text {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: qsTr("Choose the spelling to keep and press Merge. Thrum writes it into the album artist tag (and the artist tag where it was one of these spellings) of every track, so they show as one artist here and in other apps. Ctrl+Z undoes a merge.")
                font.pixelSize: 12
                color: theme.c.light_foreground
            }
            ListView {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                spacing: 8
                model: mergePopup.opened ? view.duplicates : []
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                delegate: Rectangle {
                    id: group
                    required property var modelData
                    width: ListView.view.width - 12
                    implicitHeight: groupRow.implicitHeight + 16
                    radius: Math.min(4, theme.radius)
                    color: theme.c.dark_background
                    RowLayout {
                        id: groupRow
                        anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: 10 }
                        spacing: 10
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2
                            Repeater {
                                model: group.modelData.names
                                Text {
                                    required property var modelData
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                    text: modelData.name + "   " + qsTr("%n tracks", "", modelData.tracks)
                                    font.pixelSize: 13
                                    color: theme.c.foreground
                                }
                            }
                        }
                        ComboBox {
                            id: keep
                            Layout.preferredWidth: 240
                            editable: true
                            font.pixelSize: 12
                            model: group.modelData.names.map(n => n.name)
                        }
                        PrimaryButton {
                            text: qsTr("Merge")
                            onClicked: {
                                const target = keep.editText.trim() !== "" ? keep.editText.trim() : keep.currentText
                                if (library.browse.mergeArtists(group.modelData.names.map(n => n.name), target))
                                    enabled = false
                            }
                        }
                    }
                }
            }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                Button { text: qsTr("Close"); onClicked: mergePopup.close() }
            }
        }
    }

    // A section's heading on a page.
    component SectionHeading: Text {
        Layout.fillWidth: true
        Layout.topMargin: 14
        font.pixelSize: 19
        font.bold: true
        color: theme.c.bright_foreground
    }

    // One track on a page: number, title (and artist or album), plays, length.
    // Double-click plays the page's list from it; right-click for more.
    component TrackRow: Rectangle {
        id: trackRow
        property var row: ({})
        property var rows: []
        property int number: 0
        property bool showAlbum: false
        property bool showArtist: false
        readonly property bool playing: row.id === library.playingTrackId
        implicitHeight: 40
        radius: Math.min(4, theme.radius)
        color: trackHover.hovered ? Qt.alpha(theme.listSelection, 0.35) : "transparent"
        opacity: row.online === false ? 0.5 : 1
        HoverHandler { id: trackHover }
        RowLayout {
            anchors { fill: parent; leftMargin: 8; rightMargin: 12 }
            spacing: 12
            Text {
                Layout.preferredWidth: 26
                horizontalAlignment: Text.AlignRight
                text: trackRow.playing ? "▶" : trackRow.number
                font.pixelSize: 13
                color: trackRow.playing ? theme.accent : theme.c.light_foreground
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1
                Text {
                    Layout.fillWidth: true
                    text: trackRow.row.title || ""
                    elide: Text.ElideRight
                    font.pixelSize: 13
                    color: trackRow.playing ? theme.accent : theme.c.bright_foreground
                }
                Text {
                    id: trackSubline
                    Layout.fillWidth: true
                    visible: text !== ""
                    text: trackRow.showAlbum ? (trackRow.row.album || "") : trackRow.showArtist ? (trackRow.row.artist || "") : ""
                    elide: Text.ElideRight
                    font.pixelSize: 11
                    color: theme.c.muted
                }
            }
            Text {
                visible: (trackRow.row.plays || 0) > 0
                text: qsTr("%n plays", "", trackRow.row.plays || 0)
                font.pixelSize: 11
                color: theme.c.muted
            }
            Text {
                Layout.preferredWidth: 44
                horizontalAlignment: Text.AlignRight
                text: trackRow.row.durationMs > 0 ? view.clock(trackRow.row.durationMs) : ""
                font.pixelSize: 12
                font.family: "JetBrainsMono Nerd Font"
                color: theme.c.light_foreground
            }
        }
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onDoubleClicked: (mouse) => {
                if (mouse.button !== Qt.LeftButton) return
                const ids = view.idsOf(trackRow.rows)
                library.playTrackIds(ids, Math.max(0, ids.indexOf(trackRow.row.id)), false)
            }
            onClicked: (mouse) => {
                if (mouse.button === Qt.RightButton) { trackMenu.row = trackRow.row; trackMenu.popup() }
            }
        }
        ArtistSpan { host: trackSubline; artist: trackRow.showArtist ? (trackRow.row.artist || "") : "" }
    }

    // A row of Spotify's popular list: your copy when you have it (its format
    // in an outline), else Spotify's (a green Spotify mark).
    component SpotifyRow: Rectangle {
        id: sRow
        property var spotifyItem: ({})
        property var local: null
        property int number: 0
        readonly property bool mine: local !== null
        readonly property bool playing: mine ? local.id === library.playingTrackId
                                             : backend.currentIndex >= 0 && (backend.trackAt(backend.currentIndex).path || "") === (spotifyItem.path || "-")
        implicitHeight: 40
        radius: Math.min(4, theme.radius)
        color: sHover.hovered ? Qt.alpha(theme.listSelection, 0.35) : "transparent"
        HoverHandler { id: sHover }
        RowLayout {
            anchors { fill: parent; leftMargin: 8; rightMargin: 12 }
            spacing: 12
            Text {
                Layout.preferredWidth: 26
                horizontalAlignment: Text.AlignRight
                text: sRow.playing ? "▶" : sRow.number
                font.pixelSize: 13
                color: sRow.playing ? theme.accent : theme.c.light_foreground
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1
                Text {
                    Layout.fillWidth: true
                    text: sRow.mine ? sRow.local.title : (sRow.spotifyItem.name || "")
                    elide: Text.ElideRight
                    font.pixelSize: 13
                    color: sRow.playing ? theme.accent : theme.c.bright_foreground
                }
                Text {
                    Layout.fillWidth: true
                    text: sRow.mine ? (sRow.local.album || "") : (sRow.spotifyItem.album || "")
                    elide: Text.ElideRight
                    font.pixelSize: 11
                    color: theme.c.muted
                }
            }
            // Where it plays from.
            Rectangle {
                implicitWidth: sourceLabel.implicitWidth + 14
                implicitHeight: 18
                radius: 9
                color: sRow.mine ? "transparent" : "#1db954"
                border.width: sRow.mine ? 1 : 0
                border.color: theme.accent
                Text {
                    id: sourceLabel
                    anchors.centerIn: parent
                    text: sRow.mine ? (sRow.local.format || qsTr("Library")) : qsTr("Spotify")
                    font.pixelSize: 10
                    font.bold: true
                    color: sRow.mine ? theme.accent : "#0b0b0b"
                }
                ToolTip.visible: badgeHover.hovered
                ToolTip.delay: 400
                ToolTip.text: sRow.mine ? qsTr("In your library: plays your copy") : qsTr("Not in your library: plays from Spotify")
                HoverHandler { id: badgeHover }
            }
            Text {
                Layout.preferredWidth: 44
                horizontalAlignment: Text.AlignRight
                readonly property real ms: sRow.mine ? sRow.local.durationMs : (sRow.spotifyItem.durationMs || 0)
                text: ms > 0 ? view.clock(ms) : ""
                font.pixelSize: 12
                font.family: "JetBrainsMono Nerd Font"
                color: theme.c.light_foreground
            }
        }
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onDoubleClicked: (mouse) => { if (mouse.button === Qt.LeftButton) view.playPopular(sRow.number - 1) }
            onClicked: (mouse) => {
                if (mouse.button !== Qt.RightButton) return
                if (sRow.mine) { trackMenu.row = sRow.local; trackMenu.popup() }
                else { spotifyMenu.row = sRow.spotifyItem.row; spotifyMenu.popup() }
            }
        }
    }

    Menu {
        id: spotifyTileMenu
        property int row: -1
        Material.roundedScale: theme.radius
        MenuItem { text: qsTr("Open in the Spotify view"); onTriggered: spotify.openArtistRow(spotifyTileMenu.row) }
        MenuItem { text: qsTr("Play"); onTriggered: spotify.playArtistRow(spotifyTileMenu.row) }
        MenuItem { text: qsTr("Play next"); onTriggered: spotify.playNextArtistRow(spotifyTileMenu.row) }
        MenuItem { text: qsTr("Add to Now Playing"); onTriggered: spotify.enqueueArtistRow(spotifyTileMenu.row) }
    }

    Menu {
        id: spotifyMenu
        property int row: -1
        Material.roundedScale: theme.radius
        MenuItem { text: qsTr("Play"); onTriggered: spotify.playArtistRow(spotifyMenu.row) }
        MenuItem { text: qsTr("Play next"); onTriggered: spotify.playNextArtistRow(spotifyMenu.row) }
        MenuItem { text: qsTr("Add to Now Playing"); onTriggered: spotify.enqueueArtistRow(spotifyMenu.row) }
    }

    Menu {
        id: trackMenu
        property var row: ({})
        Material.roundedScale: theme.radius
        MenuItem { text: qsTr("Play"); onTriggered: library.playTrackIds([trackMenu.row.id], 0, false) }
        MenuItem { text: qsTr("Play next"); onTriggered: library.queueTrackIds([trackMenu.row.id]) }
        MenuItem { text: qsTr("Add to Now Playing"); onTriggered: library.appendTrackIds([trackMenu.row.id]) }
        MenuSeparator { }
        MenuItem {
            text: qsTr("Go to the album")
            enabled: (trackMenu.row.albumId || 0) > 0 && !(view.page.kind === "album" && view.page.id === trackMenu.row.albumId)
            onTriggered: view.openAlbum(trackMenu.row.albumId)
        }
        MenuItem {
            text: qsTr("Go to %1").arg(trackMenu.row.artist || qsTr("the artist"))
            enabled: (trackMenu.row.artist || "") !== ""
            onTriggered: library.browse.openArtist(trackMenu.row.artist)
        }
        MenuItem { text: qsTr("Show in the track list"); onTriggered: view.showInList("track", trackMenu.row.id) }
    }

    // A tile's menu: on the home grid (the tab says what it is) or on a page.
    Menu {
        id: tileMenu
        property var row: null
        property string rowKind: ""
        Material.roundedScale: theme.radius
        onClosed: rowKind = ""
        readonly property string kind: rowKind !== "" ? rowKind
                                     : view.tab === "artists" ? "artist" : view.tab === "albums" ? "album"
                                     : view.tab === "years" ? "decade" : "genre"
        function ids() {
            if (!row) return []
            return kind === "artist" ? library.browse.artistTrackIds(row.name)
                 : kind === "album" ? library.albumTrackIds(row.id)
                 : kind === "decade" ? library.browse.decadeTrackIds(row.decade)
                 : library.browse.genreTrackIds(row.name)
        }
        MenuItem {
            text: qsTr("Open")
            onTriggered: tileMenu.kind === "artist" ? view.openArtist(tileMenu.row.name)
                       : tileMenu.kind === "album" ? view.openAlbum(tileMenu.row.id)
                       : tileMenu.kind === "decade" ? view.openDecade(tileMenu.row.decade)
                       : view.openGenre(tileMenu.row.name)
        }
        MenuItem { text: qsTr("Play"); onTriggered: library.playTrackIds(tileMenu.ids(), 0, false) }
        MenuItem { text: qsTr("Shuffle"); onTriggered: library.playTrackIds(tileMenu.ids(), 0, true) }
        MenuItem { text: qsTr("Play next"); onTriggered: library.queueTrackIds(tileMenu.ids()) }
        MenuItem { text: qsTr("Add to Now Playing"); onTriggered: library.appendTrackIds(tileMenu.ids()) }
        MenuItem {
            text: qsTr("Artist mix (with similar artists)")
            visible: tileMenu.kind === "artist"
            height: visible ? implicitHeight : 0
            onTriggered: library.playTrackIds(library.browse.artistMix(tileMenu.row.name), 0, false)
        }
        MenuSeparator { }
        MenuItem {
            text: qsTr("Go to %1").arg(tileMenu.row && tileMenu.row.artist ? tileMenu.row.artist : "")
            visible: tileMenu.kind === "album" && tileMenu.row && (tileMenu.row.artist || "") !== ""
            height: visible ? implicitHeight : 0
            onTriggered: library.browse.openArtist(tileMenu.row.artist)
        }
        MenuItem {
            text: qsTr("Find a photo again")
            visible: tileMenu.kind === "artist" && library.browse.lookups
            height: visible ? implicitHeight : 0
            onTriggered: library.browse.refreshPhoto(tileMenu.row.name)
        }
        MenuItem {
            text: qsTr("Show in the track list")
            visible: tileMenu.kind !== "decade"
            height: visible ? implicitHeight : 0
            onTriggered: view.showInList(tileMenu.kind, tileMenu.kind === "album" ? tileMenu.row.id : tileMenu.row.name)
        }
    }
}

#pragma once

#include <QHash>
#include <QObject>
#include <QSet>
#include <QStringList>
#include <QThreadPool>
#include <QVariantList>
#include <QVariantMap>
#include <atomic>
#include <memory>

class LibraryController;

// The Artists & Albums view: the library as artists, albums and genres,
// each with a page of its own, the way a streaming app shows a library.
// QML sees it as `library.browse`.
//
// An artist is the library's artist key (tracks.sort_artist): the album
// artist, else the artist, else Various Artists for a compilation; spelling
// that differs only in case counts as one artist. Every list is read when
// asked for, with one GROUP BY on the window's connection, so nothing is
// kept up to date in the background.
//
// Artist photos come from Wikipedia through the same look-up the sidebar's
// About the artist uses (MusicBrainz, then Wikidata, then Wikipedia), one
// artist at a time on a low-priority thread, only while web look-ups are on.
// What was found, or that nothing was, is remembered in
// <about cache>/artist-photos.json, so each artist is looked up once.
class BrowseController : public QObject {
    Q_OBJECT
    // Podcasts and talks (content type other than music) are left out
    // unless this is on.
    Q_PROPERTY(bool includeSpoken READ includeSpoken WRITE setIncludeSpoken NOTIFY includeSpokenChanged)
    // Goes up whenever a photo arrives, so tiles ask photo() again.
    Q_PROPERTY(int photoRevision READ photoRevision NOTIFY photoRevisionChanged)
    // Whether photos are being looked up, and how many are left.
    Q_PROPERTY(int photosPending READ photosPending NOTIFY photosPendingChanged)
    // Whether photos may be looked up on the web (the window binds this to
    // its "Look things up online" setting).
    Q_PROPERTY(bool lookups READ lookups WRITE setLookups NOTIFY lookupsChanged)
    // Spotify can show artists the library doesn't have, so openArtist()
    // opens a page for any name while this is on (the window binds it).
    Q_PROPERTY(bool spotifyArtists MEMBER m_spotifyArtists NOTIFY lookupsChanged)

public:
    explicit BrowseController(LibraryController *library);
    ~BrowseController() override;

    bool includeSpoken() const { return m_includeSpoken; }
    void setIncludeSpoken(bool on);
    int photoRevision() const { return m_photoRevision; }
    int photosPending() const { return int(m_photoQueue.size()) + (m_photoBusy ? 1 : 0); }

    // Artists: [{name, tracks, albums, plays, added, lastPlayed, coverAlbum,
    // coverTrack}]. sort is "name", "tracks", "plays", "added" or "played".
    // An empty artist (untagged files) comes last as "".
    Q_INVOKABLE QVariantList artists(const QString &sort) const;
    // Albums: [{id, title, artist, year, tracks, added, plays}]. sort is
    // "name", "artist", "year", "added" or "plays".
    Q_INVOKABLE QVariantList albums(const QString &sort) const;
    // Genres from the genre tags (a track tagged "Rock; Indie" is in
    // both): [{name, tracks, artists, albums, coverAlbum}], biggest first,
    // or by name when sort is "name".
    Q_INVOKABLE QVariantList genres(const QString &sort) const;

    // One artist's page: {name, tracks, albums (count), durationMs,
    // albumList [{id, title, year, tracks}] newest first, popular [track],
    // loose [track] (tracks with no album), appearsOn [album] (albums where
    // the artist is a track artist only)}. Empty name: untagged tracks.
    Q_INVOKABLE QVariantMap artist(const QString &name) const;
    // One album's page: {id, title, artist, year, genre, durationMs, discs,
    // tracks [track]} in disc and track order.
    Q_INVOKABLE QVariantMap album(qint64 albumId) const;
    // One genre's page: {name, tracks, artists [artist], albums [album]}.
    Q_INVOKABLE QVariantMap genre(const QString &name) const;
    // Every track by the artist, album by album (oldest first), then the
    // tracks with no album; every track in a genre, artist by artist.
    Q_INVOKABLE QVariantList artistTrackIds(const QString &name) const;

    // Artists like this one in the library, by the genres they share (most
    // shared first): [{name, tracks, albums, shared, coverAlbum, coverTrack}].
    Q_INVOKABLE QVariantList similarArtists(const QString &name, int limit = 12) const;
    // A mix: the artist's tracks with some of their similar artists',
    // shuffled together, the artist's own about every other track.
    Q_INVOKABLE QVariantList artistMix(const QString &name) const;
    // The Home tab's shelves: {recentlyAdded, recentlyPlayed (albums),
    // topArtists, rediscover (albums played before but not for half a year),
    // neverPlayed (albums never played), random (albums)}.
    Q_INVOKABLE QVariantMap home() const;
    // Decades: [{decade (1990), tracks, albums, coverAlbum}], newest first;
    // tracks with no year are left out.
    Q_INVOKABLE QVariantList decades() const;
    // One decade's page: {decade, tracks, albums [album] newest first}.
    Q_INVOKABLE QVariantMap decade(int start) const;
    Q_INVOKABLE QVariantList decadeTrackIds(int start) const;
    // Artists spelt more than one way ("Balance and Composure" and "Balance
    // And Composure", "Artist Vs Poet" and "Artist Vs. Poet"):
    // [{names [{name, tracks}], suggested}], biggest first.
    Q_INVOKABLE QVariantList duplicateArtists() const;
    // Writes target as the album artist of every track filed under one of
    // names (and as the artist where the artist was one of them), as one
    // journalled tag job that Ctrl+Z undoes. false if it couldn't start.
    Q_INVOKABLE bool mergeArtists(const QStringList &names, const QString &target);
    Q_INVOKABLE QVariantList genreTrackIds(const QString &name) const;

    // The library's name for an artist shown anywhere in the window: the
    // artist key (album artist, else artist) when there is one by that name,
    // else a track artist ("Lia" from "Neon Coast; Lia"), trying each name
    // of a joined credit in turn; "" when the library has no such artist.
    Q_INVOKABLE QString artistKey(const QString &shown) const;
    // Asks the window to open the artist's page (artistRequested). Returns
    // false, with a toast, when the library has no such artist.
    Q_INVOKABLE bool openArtist(const QString &shown);
    // Asks the window for the artist menu (right-click on a name), at the pointer.
    Q_INVOKABLE void showArtistMenu(const QString &shown) { emit artistMenuRequested(shown.trimmed(), artistKey(shown)); }
    // Asks the window to open an album's page.
    Q_INVOKABLE void openAlbum(qint64 albumId) { if (albumId > 0) emit albumRequested(albumId); }

    // The artist's photo as an art provider address without the size
    // ("image://thrum-art/photo/<encoded path>"), or "" (none yet, or none found).
    // Asking queues a look-up when there has been none; soon puts it at the
    // front of the line (the artist page that is open).
    Q_INVOKABLE QString photo(const QString &name, bool soon = false);
    // Looks the artist up again, ignoring what was remembered.
    Q_INVOKABLE void refreshPhoto(const QString &name);

    bool lookups() const { return m_lookups; }
    void setLookups(bool on);
    // Tests: where photos and the index go.
    void setCacheDir(const QString &dir);

signals:
    void includeSpokenChanged();
    void photoRevisionChanged();
    void lookupsChanged();
    void photosPendingChanged();
    // The window opens Artists & Albums at this artist (an artistKey()).
    void artistRequested(const QString &name);
    // shown: the name clicked; key: the library's name for it, or "".
    void artistMenuRequested(const QString &shown, const QString &key);
    void albumRequested(qint64 albumId);

private:
    // How an artist page picks its tracks: by artist key, or, for someone
    // who is only ever a track artist, by the track artists.
    QString artistCondition(const QString &name) const;
    QString scope(const QString &alias = QStringLiteral("t")) const;
    QVariantList trackRows(const QString &sql, const QVariantList &params) const;
    QVariantList albumRows(const QString &sql, const QVariantList &params) const;
    void loadPhotoIndex();
    void savePhotoIndex() const;
    void lookUpNext();

    LibraryController *m_library;
    bool m_includeSpoken = false;
    bool m_lookups = true;
    bool m_spotifyArtists = false;
    QString m_cacheDir;
    bool m_indexLoaded = false;
    struct Photo {
        QString file;
        qint64 checked = 0;
    };
    QHash<QString, Photo> m_photos; // lower-case name -> what the look-up found
    QStringList m_photoQueue;
    QSet<QString> m_queued;
    bool m_photoBusy = false;
    int m_photoRevision = 0;
    QThreadPool m_pool;
    std::shared_ptr<std::atomic_bool> m_alive;
};

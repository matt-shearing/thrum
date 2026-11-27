#include "browsecontroller.h"

#include "about.h"
#include "http.h"
#include "library.h"
#include "librarycontroller.h"
#include "job.h"
#include "tagwriter.h"

#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocale>
#include <QPointer>
#include <QRandomGenerator>
#include <algorithm>
#include <QRegularExpression>
#include <QSqlQuery>
#include <QThread>
#include <QUrl>

namespace {

// A look-up that found nothing is tried again after this long.
constexpr qint64 retryNothingAfter = 30LL * 24 * 3600;

QString key(const QString &name) { return name.trimmed().toLower(); }

bool run(QSqlQuery &q, const QVariantList &params) {
    for (const QVariant &p : params)
        q.addBindValue(p);
    return q.exec();
}

// Names nobody has a photo of.
bool photographable(const QString &name) {
    const QString k = key(name);
    return !k.isEmpty() && k != "various artists" && k != "unknown" && k != "unknown artist" && k != "va";
}

} // namespace

BrowseController::BrowseController(LibraryController *library)
    : QObject(library), m_library(library), m_alive(std::make_shared<std::atomic_bool>(true)) {
    m_pool.setMaxThreadCount(1);
    m_pool.setThreadPriority(QThread::LowPriority);
    m_cacheDir = About::Client::defaultCacheDir();
}

BrowseController::~BrowseController() {
    *m_alive = false;
    m_pool.waitForDone();
}

void BrowseController::setIncludeSpoken(bool on) {
    if (m_includeSpoken == on)
        return;
    m_includeSpoken = on;
    emit includeSpokenChanged();
}

void BrowseController::setLookups(bool on) {
    if (m_lookups == on)
        return;
    m_lookups = on;
    emit lookupsChanged();
    if (on)
        lookUpNext();
}

void BrowseController::setCacheDir(const QString &dir) {
    m_cacheDir = dir;
    m_indexLoaded = false;
    m_photos.clear();
}

QString BrowseController::scope(const QString &alias) const {
    return m_includeSpoken ? QStringLiteral("1") : alias + QStringLiteral(".content_type = 'music'");
}

// ---- Lists --------------------------------------------------------------------

QVariantList BrowseController::artists(const QString &sort) const {
    QVariantList out;
    Library *lib = m_library->library();
    if (!lib)
        return out;
    QString order = "name = '', name COLLATE NOCASE";
    if (sort == "tracks")
        order = "name = '', tracks DESC, name COLLATE NOCASE";
    else if (sort == "plays")
        order = "name = '', plays DESC, lastPlayed DESC, name COLLATE NOCASE";
    else if (sort == "added")
        order = "name = '', added DESC, name COLLATE NOCASE";
    else if (sort == "played")
        order = "name = '', lastPlayed IS NULL, lastPlayed DESC, name COLLATE NOCASE";
    QSqlQuery q(lib->db());
    q.setForwardOnly(true);
    // The cover is an album with a picture when there is one.
    const QString sql = QString(
        "SELECT coalesce(t.sort_artist, '') AS name, count(*) AS tracks, count(DISTINCT t.album_id), "
        "sum(t.play_count) AS plays, max(t.added) AS added, max(t.last_played) AS lastPlayed, "
        "coalesce(max(CASE WHEN a.artwork_id IS NOT NULL THEN t.album_id END), max(t.album_id)), min(t.id) "
        "FROM tracks t LEFT JOIN albums a ON a.id = t.album_id WHERE %1 "
        "GROUP BY coalesce(t.sort_artist, '') COLLATE NOCASE ORDER BY %2").arg(scope(), order);
    if (!q.exec(sql))
        return out;
    while (q.next())
        out << QVariantMap{{"name", q.value(0).toString()},       {"tracks", q.value(1).toInt()},
                           {"albums", q.value(2).toInt()},        {"plays", q.value(3).toInt()},
                           {"added", q.value(4).toLongLong()},    {"lastPlayed", q.value(5).toLongLong()},
                           {"coverAlbum", q.value(6).toLongLong()}, {"coverTrack", q.value(7).toLongLong()}};
    return out;
}

QVariantList BrowseController::albumRows(const QString &sql, const QVariantList &params) const {
    QVariantList out;
    Library *lib = m_library->library();
    if (!lib)
        return out;
    QSqlQuery q(lib->db());
    q.setForwardOnly(true);
    q.prepare(sql);
    if (!run(q, params))
        return out;
    while (q.next())
        out << QVariantMap{{"id", q.value(0).toLongLong()},   {"title", q.value(1).toString()},
                           {"artist", q.value(2).toString()}, {"year", q.value(3).toInt()},
                           {"tracks", q.value(4).toInt()},    {"added", q.value(5).toLongLong()},
                           {"plays", q.value(6).toInt()}};
    return out;
}

// The columns albumRows() reads, for an album and the tracks t of it in scope.
static const char *albumColumns =
    "SELECT a.id, a.title, coalesce(nullif(a.album_artist, ''), max(t.sort_artist), ''), "
    "coalesce(a.year, max(t.year), 0), count(*), max(t.added), sum(t.play_count) "
    "FROM tracks t JOIN albums a ON a.id = t.album_id ";

QVariantList BrowseController::albums(const QString &sort) const {
    QString order = "a.title COLLATE NOCASE";
    if (sort == "artist")
        order = "3 COLLATE NOCASE, 4, a.title COLLATE NOCASE";
    else if (sort == "year")
        order = "4 DESC, 3 COLLATE NOCASE, a.title COLLATE NOCASE";
    else if (sort == "added")
        order = "6 DESC, a.title COLLATE NOCASE";
    else if (sort == "plays")
        order = "7 DESC, a.title COLLATE NOCASE";
    return albumRows(QString(albumColumns) + QString("WHERE %1 GROUP BY a.id ORDER BY %2").arg(scope(), order), {});
}

QVariantList BrowseController::genres(const QString &sort) const {
    QVariantList out;
    Library *lib = m_library->library();
    if (!lib)
        return out;
    QSqlQuery q(lib->db());
    q.setForwardOnly(true);
    const QString sql = QString(
        "SELECT g.name, count(*) AS tracks, count(DISTINCT coalesce(t.sort_artist, '') COLLATE NOCASE), "
        "count(DISTINCT t.album_id), "
        "coalesce(max(CASE WHEN a.artwork_id IS NOT NULL THEN t.album_id END), max(t.album_id)) "
        "FROM track_genres tg JOIN genres g ON g.id = tg.genre_id JOIN tracks t ON t.id = tg.track_id "
        "LEFT JOIN albums a ON a.id = t.album_id WHERE %1 GROUP BY g.id ORDER BY %2")
        .arg(scope(), sort == "name" ? "g.name COLLATE NOCASE" : "tracks DESC, g.name COLLATE NOCASE");
    if (!q.exec(sql))
        return out;
    while (q.next())
        out << QVariantMap{{"name", q.value(0).toString()},  {"tracks", q.value(1).toInt()},
                           {"artists", q.value(2).toInt()},  {"albums", q.value(3).toInt()},
                           {"coverAlbum", q.value(4).toLongLong()}};
    return out;
}

// ---- Finding an artist ----------------------------------------------------------

QString BrowseController::artistKey(const QString &shown) const {
    Library *lib = m_library->library();
    const QString name = shown.trimmed();
    if (!lib || name.isEmpty())
        return {};
    auto find = [&](const QString &n) -> QString {
        QSqlQuery q(lib->db());
        q.prepare("SELECT sort_artist FROM tracks WHERE sort_artist = ? COLLATE NOCASE LIMIT 1");
        if (run(q, {n}) && q.next())
            return q.value(0).toString();
        q.prepare("SELECT name FROM artists WHERE name = ? COLLATE NOCASE "
                  "AND id IN (SELECT artist_id FROM track_artists) LIMIT 1");
        if (run(q, {n}) && q.next())
            return q.value(0).toString();
        return {};
    };
    QString found = find(name);
    if (!found.isEmpty())
        return found;
    // A joined credit: "Neon Coast; Lia", "A & B", "A feat. B", "A, B".
    static const QRegularExpression joins(
        QStringLiteral("\\s*(?:;|/|,|&|\\band\\b|\\bx\\b|\\bfeat\\.?|\\bft\\.|\\bfeaturing\\b|\\bwith\\b|\\bvs\\.?)\\s*"),
        QRegularExpression::CaseInsensitiveOption);
    for (const QString &part : name.split(joins, Qt::SkipEmptyParts)) {
        found = find(part.trimmed());
        if (!found.isEmpty())
            return found;
    }
    return {};
}

bool BrowseController::openArtist(const QString &shown) {
    if (!m_library->activate())
        return false;
    QString name = artistKey(shown);
    if (name.isEmpty() && m_spotifyArtists && !shown.trimmed().isEmpty()) {
        // Not here, but Spotify may know them: the first name of a credit.
        static const QRegularExpression joins(QStringLiteral("\\s*(?:;|,|&|\\bfeat\\.?|\\bft\\.|\\bfeaturing\\b)\\s*"),
                                              QRegularExpression::CaseInsensitiveOption);
        name = shown.split(joins, Qt::SkipEmptyParts).value(0).trimmed();
    }
    if (name.isEmpty()) {
        emit m_library->toast(tr("%1 isn't in your library").arg(shown.trimmed()));
        return false;
    }
    emit artistRequested(name);
    return true;
}

QString BrowseController::artistCondition(const QString &name) const {
    Library *lib = m_library->library();
    const QString byKey = QStringLiteral("coalesce(t.sort_artist, '') = ? COLLATE NOCASE");
    if (!lib || name.isEmpty())
        return byKey;
    QSqlQuery q(lib->db());
    q.prepare("SELECT 1 FROM tracks WHERE sort_artist = ? COLLATE NOCASE LIMIT 1");
    if (run(q, {name}) && q.next())
        return byKey;
    return QStringLiteral("t.id IN (SELECT ta.track_id FROM track_artists ta JOIN artists ar ON ar.id = ta.artist_id "
                          "WHERE ar.name = ? COLLATE NOCASE AND ta.role = 'artist')");
}

// ---- Pages --------------------------------------------------------------------

QVariantList BrowseController::trackRows(const QString &sql, const QVariantList &params) const {
    QVariantList out;
    Library *lib = m_library->library();
    if (!lib)
        return out;
    QSqlQuery q(lib->db());
    q.setForwardOnly(true);
    q.prepare("SELECT t.id, coalesce(nullif(t.title, ''), t.file_name), coalesce(t.artist, ''), "
              "coalesce(t.album, ''), coalesce(t.album_id, 0), coalesce(t.duration_ms, 0), t.play_count, "
              "coalesce(t.rating, 0), coalesce(t.track_no, 0), coalesce(t.disc_no, 0), "
              "t.availability = 'online', coalesce(t.format, '') " + sql);
    if (!run(q, params))
        return out;
    while (q.next())
        out << QVariantMap{{"id", q.value(0).toLongLong()},     {"title", q.value(1).toString()},
                           {"artist", q.value(2).toString()},   {"album", q.value(3).toString()},
                           {"albumId", q.value(4).toLongLong()}, {"durationMs", q.value(5).toLongLong()},
                           {"plays", q.value(6).toInt()},       {"rating", q.value(7).toInt()},
                           {"trackNo", q.value(8).toInt()},     {"disc", q.value(9).toInt()},
                           {"online", q.value(10).toBool()},     {"format", q.value(11).toString().toUpper()}};
    return out;
}

QVariantMap BrowseController::artist(const QString &name) const {
    QVariantMap page{{"name", name}};
    Library *lib = m_library->library();
    if (!lib)
        return page;
    const QString who = artistCondition(name);
    const bool trackArtistOnly = !who.startsWith(QLatin1String("coalesce"));
    const QString where = QString("WHERE %1 AND %2 ").arg(who, scope());
    QSqlQuery q(lib->db());
    q.prepare("SELECT count(*), count(DISTINCT t.album_id), coalesce(sum(t.duration_ms), 0), "
              "max(t.sort_artist) FROM tracks t " + where);
    if (run(q, {name}) && q.next()) {
        page["tracks"] = q.value(0).toInt();
        page["albums"] = q.value(1).toInt();
        page["durationMs"] = q.value(2).toLongLong();
        if (!q.value(3).toString().isEmpty() && !trackArtistOnly)
            page["name"] = q.value(3).toString();
    }
    // The header's picture when there is no photo: the newest album with a cover.
    QSqlQuery c(lib->db());
    c.prepare("SELECT t.album_id, min(t.id) FROM tracks t LEFT JOIN albums a ON a.id = t.album_id " + where +
              "GROUP BY t.album_id ORDER BY a.artwork_id IS NULL, t.album_id IS NULL, coalesce(a.year, max(t.year)) DESC LIMIT 1");
    if (run(c, {name}) && c.next()) {
        page["coverAlbum"] = c.value(0).toLongLong();
        page["coverTrack"] = c.value(1).toLongLong();
    }
    page["albumList"] = albumRows(QString(albumColumns) + where +
                                      "GROUP BY a.id ORDER BY 4 DESC, a.title COLLATE NOCASE", {name});
    // Popular: the tracks played most (or rated highest), when any were.
    page["popular"] = trackRows("FROM tracks t " + where + "AND (t.play_count > 0 OR t.rating > 0) "
                                "ORDER BY t.play_count DESC, t.rating DESC, t.last_played DESC LIMIT 10", {name});
    // Every track, for matching Spotify's list against what is here.
    page["allTracks"] = trackRows("FROM tracks t " + where + "ORDER BY t.play_count DESC, t.rating DESC LIMIT 5000", {name});
    page["loose"] = trackRows("FROM tracks t " + where + "AND t.album_id IS NULL "
                              "ORDER BY coalesce(nullif(t.title, ''), t.file_name) COLLATE NOCASE LIMIT 500", {name});
    // Albums by someone else that the artist plays on.
    page["appearsOn"] = name.isEmpty() || trackArtistOnly
        ? QVariantList()
        : albumRows(QString(albumColumns) +
                        QString("WHERE %1 AND coalesce(t.sort_artist, '') <> ? COLLATE NOCASE AND t.id IN "
                                "(SELECT ta.track_id FROM track_artists ta JOIN artists ar ON ar.id = ta.artist_id "
                                "WHERE ar.name = ? COLLATE NOCASE AND ta.role = 'artist') "
                                "GROUP BY a.id ORDER BY 4 DESC, a.title COLLATE NOCASE").arg(scope()),
                    {name, name});
    return page;
}

QVariantMap BrowseController::album(qint64 albumId) const {
    QVariantMap page{{"id", albumId}};
    Library *lib = m_library->library();
    if (!lib || albumId <= 0)
        return page;
    QSqlQuery q(lib->db());
    q.prepare("SELECT a.title, coalesce(nullif(a.album_artist, ''), max(t.sort_artist), ''), "
              "coalesce(a.year, max(t.year), 0), coalesce(sum(t.duration_ms), 0), "
              "count(DISTINCT coalesce(t.disc_no, 1)), count(t.id) "
              "FROM albums a LEFT JOIN tracks t ON t.album_id = a.id WHERE a.id = ? GROUP BY a.id");
    if (!run(q, {albumId}) || !q.next())
        return page;
    page["title"] = q.value(0).toString();
    page["artist"] = q.value(1).toString();
    page["year"] = q.value(2).toInt();
    page["durationMs"] = q.value(3).toLongLong();
    page["discs"] = q.value(4).toInt();
    page["trackCount"] = q.value(5).toInt();
    QSqlQuery g(lib->db());
    g.prepare("SELECT g.name FROM track_genres tg JOIN genres g ON g.id = tg.genre_id "
              "JOIN tracks t ON t.id = tg.track_id WHERE t.album_id = ? GROUP BY g.id ORDER BY count(*) DESC LIMIT 3");
    QStringList genres;
    if (run(g, {albumId}))
        while (g.next())
            genres << g.value(0).toString();
    page["genres"] = genres;
    page["tracks"] = trackRows("FROM tracks t WHERE t.album_id = ? ORDER BY t.disc_no, t.track_no, t.rel_path",
                               {albumId});
    return page;
}

QVariantMap BrowseController::genre(const QString &name) const {
    QVariantMap page{{"name", name}};
    Library *lib = m_library->library();
    if (!lib)
        return page;
    const QString in = QString("t.id IN (SELECT tg.track_id FROM track_genres tg JOIN genres g ON g.id = tg.genre_id "
                               "WHERE g.name = ? COLLATE NOCASE) AND %1 ").arg(scope());
    QSqlQuery q(lib->db());
    q.setForwardOnly(true);
    q.prepare("SELECT coalesce(t.sort_artist, '') AS name, count(*) AS tracks, count(DISTINCT t.album_id), "
              "coalesce(max(CASE WHEN a.artwork_id IS NOT NULL THEN t.album_id END), max(t.album_id)), min(t.id) "
              "FROM tracks t LEFT JOIN albums a ON a.id = t.album_id WHERE " + in +
              "GROUP BY coalesce(t.sort_artist, '') COLLATE NOCASE ORDER BY name = '', tracks DESC, name COLLATE NOCASE");
    QVariantList artists;
    int tracks = 0;
    if (run(q, {name}))
        while (q.next()) {
            tracks += q.value(1).toInt();
            artists << QVariantMap{{"name", q.value(0).toString()}, {"tracks", q.value(1).toInt()},
                                   {"albums", q.value(2).toInt()},  {"coverAlbum", q.value(3).toLongLong()},
                                   {"coverTrack", q.value(4).toLongLong()}};
        }
    page["tracks"] = tracks;
    page["artists"] = artists;
    QSqlQuery c(lib->db());
    c.prepare("SELECT t.album_id FROM tracks t JOIN albums a ON a.id = t.album_id WHERE " + in +
              "GROUP BY t.album_id ORDER BY a.artwork_id IS NULL, count(*) DESC LIMIT 1");
    if (run(c, {name}) && c.next())
        page["coverAlbum"] = c.value(0).toLongLong();
    page["albums"] = albumRows(QString(albumColumns) + "WHERE " + in +
                                   "GROUP BY a.id ORDER BY 4 DESC, a.title COLLATE NOCASE", {name});
    return page;
}

QVariantList BrowseController::artistTrackIds(const QString &name) const {
    QVariantList out;
    Library *lib = m_library->library();
    if (!lib)
        return out;
    QSqlQuery q(lib->db());
    q.setForwardOnly(true);
    q.prepare(QString("SELECT t.id FROM tracks t LEFT JOIN albums a ON a.id = t.album_id "
                      "WHERE " + artistCondition(name) + " AND %1 "
                      "ORDER BY t.album_id IS NULL, coalesce(a.year, t.year, 9999), a.title COLLATE NOCASE, "
                      "t.album_id, t.disc_no, t.track_no, t.rel_path").arg(scope()));
    if (run(q, {name}))
        while (q.next())
            out << q.value(0).toLongLong();
    return out;
}

QVariantList BrowseController::genreTrackIds(const QString &name) const {
    QVariantList out;
    Library *lib = m_library->library();
    if (!lib)
        return out;
    QSqlQuery q(lib->db());
    q.setForwardOnly(true);
    q.prepare(QString("SELECT t.id FROM tracks t WHERE t.id IN (SELECT tg.track_id FROM track_genres tg "
                      "JOIN genres g ON g.id = tg.genre_id WHERE g.name = ? COLLATE NOCASE) AND %1 "
                      "ORDER BY t.sort_artist COLLATE NOCASE, t.album COLLATE NOCASE, t.disc_no, t.track_no").arg(scope()));
    if (run(q, {name}))
        while (q.next())
            out << q.value(0).toLongLong();
    return out;
}

// ---- Similar artists, mixes, home, decades ----------------------------------------

QVariantList BrowseController::similarArtists(const QString &name, int limit) const {
    QVariantList out;
    Library *lib = m_library->library();
    if (!lib || name.isEmpty())
        return out;
    QSqlQuery q(lib->db());
    q.setForwardOnly(true);
    q.prepare(QString(
        "WITH g AS (SELECT tg.genre_id, count(*) AS n FROM track_genres tg JOIN tracks t ON t.id = tg.track_id "
        "  JOIN genres gn ON gn.id = tg.genre_id "
        "  WHERE coalesce(t.sort_artist, '') = ? COLLATE NOCASE AND gn.name NOT IN ('Other', 'Unknown', 'Podcast', 'Speech') "
        "  GROUP BY tg.genre_id) "
        "SELECT t.sort_artist AS a, count(DISTINCT tg.genre_id) AS shared, count(DISTINCT t.id) AS tracks, "
        "count(DISTINCT t.album_id), coalesce(max(CASE WHEN al.artwork_id IS NOT NULL THEN t.album_id END), max(t.album_id)), "
        "min(t.id) FROM track_genres tg JOIN tracks t ON t.id = tg.track_id LEFT JOIN albums al ON al.id = t.album_id "
        "WHERE tg.genre_id IN (SELECT genre_id FROM g) AND coalesce(t.sort_artist, '') <> '' "
        "AND t.sort_artist <> ? COLLATE NOCASE AND t.sort_artist <> 'Various Artists' AND %1 "
        "GROUP BY t.sort_artist COLLATE NOCASE ORDER BY shared DESC, sum(t.play_count) DESC, tracks DESC LIMIT ?").arg(scope()));
    if (run(q, {name, name, limit}))
        while (q.next())
            out << QVariantMap{{"name", q.value(0).toString()},    {"shared", q.value(1).toInt()},
                               {"tracks", q.value(2).toInt()},     {"albums", q.value(3).toInt()},
                               {"coverAlbum", q.value(4).toLongLong()}, {"coverTrack", q.value(5).toLongLong()}};
    return out;
}

QVariantList BrowseController::artistMix(const QString &name) const {
    QVariantList own = artistTrackIds(name);
    std::shuffle(own.begin(), own.end(), *QRandomGenerator::global());
    own = own.mid(0, 40);
    QVariantList others;
    for (const QVariant &v : similarArtists(name, 8)) {
        QVariantList theirs = artistTrackIds(v.toMap().value("name").toString());
        std::shuffle(theirs.begin(), theirs.end(), *QRandomGenerator::global());
        others += theirs.mid(0, 6);
    }
    std::shuffle(others.begin(), others.end(), *QRandomGenerator::global());
    // The artist's own every other track, while both last.
    QVariantList mix;
    int a = 0, b = 0;
    while (a < own.size() || b < others.size()) {
        if (a < own.size())
            mix << own[a++];
        if (b < others.size())
            mix << others[b++];
    }
    return mix;
}

QVariantMap BrowseController::home() const {
    QVariantMap page;
    const QString base = QString(albumColumns) + "WHERE " + scope() + " GROUP BY a.id ";
    page["recentlyAdded"] = albumRows(base + "ORDER BY max(t.added) DESC LIMIT 24", {});
    page["recentlyPlayed"] = albumRows(base + "HAVING max(t.last_played) IS NOT NULL ORDER BY max(t.last_played) DESC LIMIT 24", {});
    const qint64 halfYear = QDateTime::currentSecsSinceEpoch() - 182 * 86400;
    page["rediscover"] = albumRows(base + QString("HAVING sum(t.play_count) > 0 AND max(t.last_played) < %1 "
                                                 "ORDER BY sum(t.play_count) DESC LIMIT 24").arg(halfYear), {});
    page["neverPlayed"] = albumRows(base + "HAVING sum(t.play_count) = 0 ORDER BY random() LIMIT 24", {});
    page["random"] = albumRows(base + "ORDER BY random() LIMIT 24", {});
    QVariantList top;
    for (const QVariant &v : artists("plays")) {
        const QVariantMap m = v.toMap();
        if (m.value("plays").toInt() <= 0 || m.value("name").toString().isEmpty() || top.size() >= 18)
            break;
        top << m;
    }
    page["topArtists"] = top;
    return page;
}

QVariantList BrowseController::decades() const {
    QVariantList out;
    Library *lib = m_library->library();
    if (!lib)
        return out;
    QSqlQuery q(lib->db());
    q.setForwardOnly(true);
    if (!q.exec(QString("SELECT (coalesce(a.year, t.year) / 10) * 10 AS d, count(*), count(DISTINCT t.album_id), "
                        "coalesce(max(CASE WHEN a.artwork_id IS NOT NULL THEN t.album_id END), max(t.album_id)) "
                        "FROM tracks t LEFT JOIN albums a ON a.id = t.album_id "
                        "WHERE coalesce(a.year, t.year) > 1000 AND %1 GROUP BY d ORDER BY d DESC").arg(scope())))
        return out;
    while (q.next())
        out << QVariantMap{{"decade", q.value(0).toInt()}, {"tracks", q.value(1).toInt()},
                           {"albums", q.value(2).toInt()}, {"coverAlbum", q.value(3).toLongLong()}};
    return out;
}

QVariantMap BrowseController::decade(int start) const {
    QVariantMap page{{"decade", start}};
    const QString in = QString("coalesce(a.year, t.year) BETWEEN %1 AND %2 AND %3 ").arg(start).arg(start + 9).arg(scope());
    page["albums"] = albumRows(QString(albumColumns) + "WHERE " + in + "GROUP BY a.id ORDER BY 4 DESC, 3 COLLATE NOCASE", {});
    page["tracks"] = decadeTrackIds(start).size();
    return page;
}

QVariantList BrowseController::decadeTrackIds(int start) const {
    QVariantList out;
    Library *lib = m_library->library();
    if (!lib)
        return out;
    QSqlQuery q(lib->db());
    q.setForwardOnly(true);
    if (q.exec(QString("SELECT t.id FROM tracks t LEFT JOIN albums a ON a.id = t.album_id "
                       "WHERE coalesce(a.year, t.year) BETWEEN %1 AND %2 AND %3 "
                       "ORDER BY coalesce(a.year, t.year), a.title COLLATE NOCASE, t.album_id, t.disc_no, t.track_no")
                   .arg(start).arg(start + 9).arg(scope())))
        while (q.next())
            out << q.value(0).toLongLong();
    return out;
}

// ---- Artists spelt more than one way ------------------------------------------------

// "The Balance & Composure!" and "balance and composure" are the same key.
static QString artistLooseKey(QString s) {
    s = s.toCaseFolded().normalized(QString::NormalizationForm_KD);
    s.replace(QLatin1String("&"), QLatin1String(" and "));
    s.replace(QLatin1String(" + "), QLatin1String(" and "));
    QString out;
    for (const QChar ch : std::as_const(s))
        if (ch.isLetterOrNumber() || ch.isSpace())
            out += ch;
    out = out.simplified();
    if (out.startsWith(QLatin1String("the ")))
        out = out.mid(4);
    out.remove(' ');
    return out;
}

QVariantList BrowseController::duplicateArtists() const {
    QVariantList out;
    Library *lib = m_library->library();
    if (!lib)
        return out;
    QSqlQuery q(lib->db());
    q.setForwardOnly(true);
    // Exact spellings (not folded by case, so "And" and "and" both show).
    if (!q.exec("SELECT sort_artist, count(*) FROM tracks WHERE coalesce(sort_artist, '') <> '' GROUP BY sort_artist"))
        return out;
    QHash<QString, QList<QPair<QString, int>>> groups;
    while (q.next())
        groups[artistLooseKey(q.value(0).toString())] << qMakePair(q.value(0).toString(), q.value(1).toInt());
    QList<QPair<int, QVariantMap>> found;
    for (auto it = groups.begin(); it != groups.end(); ++it) {
        if (it->size() < 2 || it.key().isEmpty())
            continue;
        auto names = *it;
        std::sort(names.begin(), names.end(), [](const auto &a, const auto &b) { return a.second > b.second; });
        QVariantList list;
        int total = 0;
        for (const auto &n : names) {
            list << QVariantMap{{"name", n.first}, {"tracks", n.second}};
            total += n.second;
        }
        found << qMakePair(total, QVariantMap{{"names", list}, {"suggested", names.first().first}, {"tracks", total}});
    }
    std::sort(found.begin(), found.end(), [](const auto &a, const auto &b) { return a.first > b.first; });
    for (const auto &f : found)
        out << f.second;
    return out;
}

bool BrowseController::mergeArtists(const QStringList &names, const QString &target) {
    Library *lib = m_library->library();
    const QString to = target.trimmed();
    if (!lib || names.isEmpty() || to.isEmpty())
        return false;
    QList<TagEdit> edits;
    QSqlQuery q(lib->db());
    q.setForwardOnly(true);
    q.prepare(QString("SELECT id, coalesce(album_artist, ''), coalesce(artist, ''), coalesce(sort_artist, '') FROM tracks "
                      "WHERE sort_artist IN (%1)").arg(QStringList(names.size(), "?").join(',')));
    QVariantList params;
    for (const QString &n : names)
        params << n;
    if (!run(q, params))
        return false;
    while (q.next()) {
        const qint64 id = q.value(0).toLongLong();
        if (q.value(1).toString() != to)
            edits << TagEdit{id, "albumartist", to, {}, {}};
        if (names.contains(q.value(2).toString()) && q.value(2).toString() != to)
            edits << TagEdit{id, "artist", to, {}, {}};
    }
    if (edits.isEmpty())
        return false;
    const QString sandbox = m_library->writeSandbox();
    QPointer<LibraryController> controller(m_library);
    return m_library->runJob(
        "tag", tr("Merging %1 into %2").arg(names.join(", "), to),
        [edits, sandbox](Library &library, Job *job) {
            TagWriter writer(library, job);
            writer.setSandbox(sandbox); // tests fence every write into a folder
            TagWriteOptions options;
            options.source = "merge-artists";
            return writer.apply(edits, options).toJson();
        },
        [controller, to](const QJsonObject &r) {
            if (!controller)
                return;
            controller->refreshAll();
            const int changed = r.value("changed").toInt(), failed = r.value("failed").toInt();
            emit controller->toast(failed > 0 ? tr("Merged into %1: %2 tracks changed, %3 failed").arg(to).arg(changed).arg(failed)
                                              : tr("Merged into %1: %2 tracks changed  ·  Ctrl+Z undoes").arg(to).arg(changed));
        });
}

// ---- Photos -------------------------------------------------------------------

void BrowseController::loadPhotoIndex() {
    if (m_indexLoaded)
        return;
    m_indexLoaded = true;
    QFile f(m_cacheDir + "/artist-photos.json");
    if (!f.open(QIODevice::ReadOnly))
        return;
    const QJsonObject o = QJsonDocument::fromJson(f.readAll()).object();
    for (auto it = o.begin(); it != o.end(); ++it) {
        const QJsonObject e = it.value().toObject();
        Photo p;
        p.file = e.value("file").toString();
        p.checked = qint64(e.value("checked").toDouble());
        if (!p.file.isEmpty() && !QFileInfo::exists(p.file))
            continue; // the cache was cleared: look again
        m_photos.insert(it.key(), p);
    }
}

void BrowseController::savePhotoIndex() const {
    QJsonObject o;
    for (auto it = m_photos.begin(); it != m_photos.end(); ++it)
        o.insert(it.key(), QJsonObject{{"file", it->file}, {"checked", double(it->checked)}});
    QDir().mkpath(m_cacheDir);
    QFile f(m_cacheDir + "/artist-photos.json.tmp");
    if (!f.open(QIODevice::WriteOnly | QIODevice::Truncate))
        return;
    f.write(QJsonDocument(o).toJson(QJsonDocument::Compact));
    f.close();
    QFile::remove(m_cacheDir + "/artist-photos.json");
    f.rename(m_cacheDir + "/artist-photos.json");
}

// The art provider's address for a photo file: "image://thrum-art/photo/<path in
// URL-safe base64>"; the view adds the size and "?r=" for a round crop.
static QString photoUrl(const QString &file) {
    return QStringLiteral("image://thrum-art/photo/") +
           QString::fromLatin1(file.toUtf8().toBase64(QByteArray::Base64UrlEncoding | QByteArray::OmitTrailingEquals));
}

QString BrowseController::photo(const QString &name, bool soon) {
    if (!photographable(name))
        return {};
    loadPhotoIndex();
    const QString k = key(name);
    const auto it = m_photos.constFind(k);
    if (it != m_photos.constEnd()) {
        if (!it->file.isEmpty())
            return photoUrl(it->file);
        if (QDateTime::currentSecsSinceEpoch() - it->checked < retryNothingAfter)
            return {};
    }
    if (m_lookups && soon && m_queued.contains(k)) {
        // Already waiting: to the front.
        for (int i = 0; i < m_photoQueue.size(); ++i)
            if (key(m_photoQueue[i]) == k) {
                m_photoQueue.move(i, 0);
                break;
            }
    } else if (m_lookups && !m_queued.contains(k)) {
        m_queued.insert(k);
        if (soon)
            m_photoQueue.prepend(name);
        else
            m_photoQueue << name;
        // Started from the event loop: photo() is called from bindings.
        QMetaObject::invokeMethod(this, &BrowseController::lookUpNext, Qt::QueuedConnection);
        QMetaObject::invokeMethod(this, &BrowseController::photosPendingChanged, Qt::QueuedConnection);
    }
    return {};
}

void BrowseController::refreshPhoto(const QString &name) {
    loadPhotoIndex();
    m_photos.remove(key(name));
    m_queued.remove(key(name));
    photo(name, true);
}

void BrowseController::lookUpNext() {
    if (m_photoBusy || m_photoQueue.isEmpty() || !m_lookups)
        return;
    const QString name = m_photoQueue.takeFirst();
    m_photoBusy = true;
    emit photosPendingChanged();
    const QString dbPath = m_library->hasDatabase() ? m_library->databasePath() : QString();
    const QString cacheDir = m_cacheDir;
    const QString lang = About::wikiLanguage(QLocale().name());
    auto alive = m_alive;
    QPointer<BrowseController> self(this);
    m_pool.start([=] {
        if (!*alive)
            return;
        std::unique_ptr<Library> library;
        if (!dbPath.isEmpty()) {
            library = std::make_unique<Library>(dbPath);
            if (!library->open())
                library.reset();
        }
        QString file;
        bool answered = false;
        if (!Net::Config::forcedOffline(library.get())) {
            // A MusicBrainz artist id from the tags makes the match certain.
            QString mbid;
            if (library) {
                QSqlQuery q(library->db());
                q.prepare("SELECT coalesce(nullif(mb_album_artist_id, ''), mb_artist_id) FROM tracks "
                          "WHERE sort_artist = ? COLLATE NOCASE AND coalesce(mb_album_artist_id, mb_artist_id, '') <> '' LIMIT 1");
                q.addBindValue(name);
                if (q.exec() && q.next())
                    mbid = q.value(0).toString();
            }
            Net::HttpClient http(library.get());
            About::Client client(http, cacheDir);
            const About::Summary s = client.artist(name, mbid, lang);
            file = s.imageFile;
            answered = !client.offline();
        }
        QMetaObject::invokeMethod(self, [self, name, file, answered] {
            if (!self)
                return;
            self->m_photoBusy = false;
            if (answered || !file.isEmpty()) {
                self->m_photos.insert(key(name), Photo{file, QDateTime::currentSecsSinceEpoch()});
                self->savePhotoIndex();
            } else {
                self->m_queued.remove(key(name)); // offline: ask again next time
            }
            if (!file.isEmpty()) {
                ++self->m_photoRevision;
                emit self->photoRevisionChanged();
            }
            if (!answered) {
                // Offline: drop the rest, to be asked for again later.
                for (const QString &n : std::as_const(self->m_photoQueue))
                    self->m_queued.remove(key(n));
                self->m_photoQueue.clear();
            }
            emit self->photosPendingChanged();
            self->lookUpNext();
        }, Qt::QueuedConnection);
    });
}

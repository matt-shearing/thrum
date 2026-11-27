// Artists & Albums (BrowseController): the lists, the pages, the scope,
// play by id, and "Show in the track list", over the made-up fixture library.
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QtTest>

#include "browsecontroller.h"
#include "fixture_library.h"
#include "library.h"
#include "librarycontroller.h"
#include "player.h"

namespace {

QStringList names(const QVariantList &rows, const char *field = "name") {
    QStringList out;
    for (const QVariant &v : rows)
        out << v.toMap().value(field).toString();
    return out;
}

} // namespace

class BrowseTests : public QObject {
    Q_OBJECT

    QTemporaryDir m_dir;
    QString m_db;

private slots:
    void initTestCase() {
        m_db = m_dir.filePath("library.db");
        Library library(m_db);
        QVERIFY(library.open());
        QVERIFY(Fixture::fill(library));
    }

    void listsArtistsByTheirLibraryKey() {
        LibraryController controller(m_db);
        controller.setWatching(false);
        QVERIFY(controller.activate());
        BrowseController *browse = controller.browse();
        browse->setLookups(false);

        // Music only: the audiobook's reader is left out; the untagged file
        // is an artist with no name, last; the compilation is Various Artists.
        QVariantList artists = browse->artists("name");
        QCOMPARE(names(artists), QStringList({"Neon Coast", "Pet Dogs", "The Lovers", "Various Artists", "歌手", ""}));
        const QVariantMap neon = artists[0].toMap();
        QCOMPARE(neon.value("tracks").toInt(), 3);
        QCOMPARE(neon.value("albums").toInt(), 1);
        QCOMPARE(neon.value("plays").toInt(), 42);
        QVERIFY(neon.value("coverAlbum").toLongLong() > 0);

        // Most played first; the nameless artist stays last whatever the sort.
        artists = browse->artists("plays");
        QCOMPARE(names(artists).first(), QString("The Lovers")); // 52 plays
        QCOMPARE(names(artists).last(), QString());

        // Podcasts and talks on: the reader comes in.
        QSignalSpy scope(browse, &BrowseController::includeSpokenChanged);
        browse->setIncludeSpoken(true);
        QCOMPARE(scope.count(), 1);
        QVERIFY(names(browse->artists("name")).contains("Reader"));
        browse->setIncludeSpoken(false);
    }

    void listsAlbumsAndGenres() {
        LibraryController controller(m_db);
        controller.setWatching(false);
        QVERIFY(controller.activate());
        BrowseController *browse = controller.browse();

        QCOMPARE(names(browse->albums("name"), "title"),
                 QStringList({"Go", "Live at Home", "Night Drive", "Summer Mix", "夜"}));
        // Newest first; the compilation's artist is Various Artists.
        const QVariantList byYear = browse->albums("year");
        QCOMPARE(byYear[0].toMap().value("title").toString(), QString("夜"));
        const QVariantMap mix = byYear[1].toMap();
        QCOMPARE(mix.value("title").toString(), QString("Summer Mix"));
        QCOMPARE(mix.value("artist").toString(), QString("Various Artists"));
        QCOMPARE(mix.value("year").toInt(), 2004);
        QCOMPARE(mix.value("tracks").toInt(), 3);

        // A track tagged "Synthwave; Pop" is in both.
        const QVariantList genres = browse->genres("tracks");
        QCOMPARE(genres[0].toMap().value("name").toString(), QString("Pop"));
        QCOMPARE(genres[0].toMap().value("tracks").toInt(), 4);
        QCOMPARE(names(browse->genres("name")).mid(0, 3), QStringList({"Christmas", "J-Pop", "Pop"}));
    }

    void buildsArtistAlbumAndGenrePages() {
        LibraryController controller(m_db);
        controller.setWatching(false);
        QVERIFY(controller.activate());
        BrowseController *browse = controller.browse();

        // Spelling that differs only in case is the same artist.
        QVariantMap neon = browse->artist("neon coast");
        QCOMPARE(neon.value("name").toString(), QString("Neon Coast"));
        QCOMPARE(neon.value("tracks").toInt(), 3);
        QCOMPARE(neon.value("durationMs").toLongLong(), qint64(245000 + 185000 + 320000));
        QCOMPARE(names(neon.value("albumList").toList(), "title"), QStringList({"Night Drive"}));
        // Most played: the played tracks, most first; the unplayed one is left out.
        QCOMPARE(names(neon.value("popular").toList(), "title"), QStringList({"Coastline", "Midnight Highway"}));
        QVERIFY(neon.value("loose").toList().isEmpty());

        // Lia only sings on Afterglow, on Neon Coast's album: her page is
        // built from the tracks she is credited on.
        const QVariantMap lia = browse->artist("Lia");
        QCOMPARE(lia.value("tracks").toInt(), 1);
        QCOMPARE(names(lia.value("albumList").toList(), "title"), QStringList({"Night Drive"}));
        QVERIFY(lia.value("appearsOn").toList().isEmpty());
        QCOMPARE(browse->artistTrackIds("Lia").size(), 1);
        // Neon Coast's own page lists Night Drive under Albums, not Appears on.
        QVERIFY(neon.value("appearsOn").toList().isEmpty());

        // The untagged file has no album: it shows as a loose track.
        const QVariantMap nobody = browse->artist("");
        QCOMPARE(nobody.value("tracks").toInt(), 1);
        QCOMPARE(names(nobody.value("loose").toList(), "title"), QStringList({"untagged-file"}));

        // The album page: disc and track order, two discs, its genres.
        const qint64 nightDrive = neon.value("albumList").toList()[0].toMap().value("id").toLongLong();
        const QVariantMap album = browse->album(nightDrive);
        QCOMPARE(album.value("title").toString(), QString("Night Drive"));
        QCOMPARE(album.value("artist").toString(), QString("Neon Coast"));
        QCOMPARE(album.value("year").toInt(), 1997);
        QCOMPARE(album.value("discs").toInt(), 2);
        QCOMPARE(names(album.value("tracks").toList(), "title"),
                 QStringList({"Midnight Highway", "Coastline", "Afterglow"}));
        QCOMPARE(album.value("genres").toStringList().first(), QString("Synthwave"));

        // The genre page: its artists, biggest first, and its albums.
        const QVariantMap pop = browse->genre("pop");
        QCOMPARE(pop.value("tracks").toInt(), 4);
        QCOMPARE(names(pop.value("artists").toList()), QStringList({"Various Artists", "Neon Coast", "Pet Dogs"}));
        QCOMPARE(pop.value("albums").toList().size(), 3);

        // The artist's tracks in album order; a genre's, artist by artist.
        QCOMPARE(browse->artistTrackIds("Neon Coast").size(), 3);
        QCOMPARE(browse->genreTrackIds("Rock").size(), 3);
    }

    void findsSimilarArtistsMixesHomeAndDecades() {
        LibraryController controller(m_db);
        controller.setWatching(false);
        QVERIFY(controller.activate());
        BrowseController *browse = controller.browse();

        // Neon Coast plays Synthwave and Pop: Pet Dogs (Pop) is like them;
        // Various Artists never counts as an artist to suggest.
        const QStringList similar = names(browse->similarArtists("Neon Coast"));
        QVERIFY(similar.contains("Pet Dogs"));
        QVERIFY(!similar.contains("Various Artists"));
        QVERIFY(!similar.contains("Neon Coast"));
        // The mix has every one of Neon Coast's tracks and some of theirs.
        const QVariantList mix = browse->artistMix("Neon Coast");
        QVERIFY(mix.size() > 3);
        for (const QVariant &id : browse->artistTrackIds("Neon Coast"))
            QVERIFY(mix.contains(id));

        // Home: recently added albums newest first; top artists by plays.
        const QVariantMap home = browse->home();
        QCOMPARE(home.value("recentlyAdded").toList().first().toMap().value("title").toString(), QString("Summer Mix"));
        QCOMPARE(names(home.value("topArtists").toList()).first(), QString("The Lovers"));
        QVERIFY(!home.value("random").toList().isEmpty());

        // Decades, newest first; a decade's albums and tracks.
        const QVariantList decades = browse->decades();
        QCOMPARE(decades.first().toMap().value("decade").toInt(), 2010);
        QCOMPARE(decades.last().toMap().value("decade").toInt(), 1980);
        const QVariantMap nineties = browse->decade(1990);
        QCOMPARE(names(nineties.value("albums").toList(), "title"), QStringList({"Night Drive", "Go"}));
        QCOMPARE(nineties.value("tracks").toInt(), 4);
        QCOMPARE(browse->decadeTrackIds(1990).size(), 4);
    }

    void findsArtistsSpeltMoreThanOneWay() {
        QTemporaryDir dir;
        Library library(dir.filePath("dupes.db"));
        QVERIFY(library.open());
        QVERIFY(Fixture::fill(library));
        // Two more spellings of Neon Coast, and one of The Lovers.
        QSqlQuery q(library.db());
        QVERIFY(q.exec("UPDATE tracks SET sort_artist = 'neon coast!' WHERE title = 'Coastline'"));
        QVERIFY(q.exec("UPDATE tracks SET sort_artist = 'Neon  Coast' WHERE title = 'Afterglow'"));
        QVERIFY(q.exec("UPDATE tracks SET sort_artist = 'Lovers' WHERE title = 'Glove Box'"));
        LibraryController controller(dir.filePath("dupes.db"));
        controller.setWatching(false);
        QVERIFY(controller.activate());
        const QVariantList dupes = controller.browse()->duplicateArtists();
        QCOMPARE(dupes.size(), 2);
        const QVariantMap neon = dupes.first().toMap();
        QCOMPARE(neon.value("names").toList().size(), 3);
        QCOMPARE(neon.value("tracks").toInt(), 3);
        QStringList lovers = names(dupes.last().toMap().value("names").toList());
        lovers.sort();
        QCOMPARE(lovers, QStringList({"Lovers", "The Lovers"}));
        // Nothing to merge into: refused before any job starts.
        QVERIFY(!controller.browse()->mergeArtists({"Lovers"}, ""));
    }

    void playsQueuesAndAddsTracksById() {
        LibraryController controller(m_db);
        controller.setWatching(false);
        Player player;
        player.setMuted(true);
        controller.setPlayer(&player);
        QVERIFY(controller.activate());
        // The fixture's /music isn't there, so opening marked it offline.
        QSqlQuery(controller.library()->db()).exec("UPDATE volumes SET online = 1");
        QSqlQuery(controller.library()->db()).exec("UPDATE tracks SET availability = 'online'");
        BrowseController *browse = controller.browse();

        const QVariantList ids = browse->artistTrackIds("Neon Coast");
        QCOMPARE(controller.playTrackIds(ids, 1, false), 3);
        player.stop();
        QCOMPARE(player.playlist()->count(), 3);
        QCOMPARE(player.currentIndex(), 1);
        QCOMPARE(player.playlist()->at(1).title, QString("Coastline"));

        // Shuffle: the same tracks, from the first of the shuffled order.
        QCOMPARE(controller.playTrackIds(browse->genreTrackIds("Pop"), 2, true), 4);
        player.stop();
        QCOMPARE(player.playlist()->count(), 4);
        QCOMPARE(player.currentIndex(), 0);

        QCOMPARE(controller.appendTrackIds(browse->artistTrackIds("The Lovers")), 2);
        QCOMPARE(player.playlist()->count(), 6);
        QCOMPARE(controller.queueTrackIds(browse->artistTrackIds("Pet Dogs")), 1);
        QCOMPARE(player.playlist()->at(1).title, QString("Go West"));
        QCOMPARE(controller.playTrackIds({}, 0, false), 0);
    }

    void showsAnArtistAlbumOrGenreInTheTrackList() {
        LibraryController controller(m_db);
        controller.setWatching(false);
        QVERIFY(controller.activate());

        int row = controller.showInList("artist", "Neon Coast");
        QVERIFY(row > 0);
        QCOMPARE(controller.currentKind(), QString("albumartist"));
        QCOMPARE(controller.tracks()->count(), 3);

        row = controller.showInList("genre", "rock");
        QVERIFY(row > 0);
        QCOMPARE(controller.currentKind(), QString("genre"));
        QCOMPARE(controller.tracks()->count(), 3);

        const qint64 album = controller.browse()->albums("name")[0].toMap().value("id").toLongLong(); // Go
        QVERIFY(controller.showInList("album", album) > 0);
        QCOMPARE(controller.tracks()->count(), 1);

        QCOMPARE(controller.showInList("genre", "No Such Genre"), -1);

        // The tree has the view's own node, which shows no tracks.
        const int browseRow = controller.tree()->rowOfKey("browse");
        QCOMPARE(browseRow, 1);
        controller.selectNode(browseRow);
        QCOMPARE(controller.currentKind(), QString("browse"));
        QCOMPARE(controller.tracks()->count(), 0);
    }

    void remembersPhotoLookUps() {
        // Nothing is looked up while look-ups are off, and the index on disk
        // is read back: a photo found earlier comes as an art provider address.
        QTemporaryDir cache;
        const QString picture = cache.filePath("abc.jpeg");
        QFile f(picture);
        QVERIFY(f.open(QIODevice::WriteOnly));
        f.write("not really a jpeg");
        f.close();
        QFile index(cache.filePath("artist-photos.json"));
        QVERIFY(index.open(QIODevice::WriteOnly));
        index.write(QJsonDocument(QJsonObject{{"neon coast", QJsonObject{{"file", picture}, {"checked", 1.0}}},
                                              {"pet dogs", QJsonObject{{"file", ""}, {"checked", 9e12}}}})
                        .toJson());
        index.close();

        LibraryController controller(m_db);
        controller.setWatching(false);
        QVERIFY(controller.activate());
        BrowseController *browse = controller.browse();
        browse->setLookups(false);
        browse->setCacheDir(cache.path());
        const QString url = browse->photo("Neon Coast");
        QVERIFY(url.startsWith("image://thrum-art/photo/"));
        const QByteArray encoded = url.section('/', 4).toLatin1();
        QCOMPARE(QString::fromUtf8(QByteArray::fromBase64(encoded, QByteArray::Base64UrlEncoding)), picture);
        QCOMPARE(browse->photo("Pet Dogs"), QString()); // looked for, none found, not long ago
        QCOMPARE(browse->photo("Various Artists"), QString());
        QCOMPARE(browse->photosPending(), 0);
    }
};

int runBrowseTests(int argc, char **argv) {
    BrowseTests tests;
    return QTest::qExec(&tests, argc, argv);
}

#include "browse_tests.moc"

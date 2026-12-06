import Foundation
import SQLite3
import Testing
@testable import MusicManager

@MainActor
struct MediaLibraryBuilderTests {

    @Test func importedSongIsDatedWhenItWasImported() throws {
        let created = try MediaLibraryBuilder.createDatabase(songs: [song("Old file")], version: .unknown)

        #expect(isRecent(try int("SELECT date_added FROM item", in: created.dbURL)))
        #expect(isRecent(try int("SELECT date_downloaded FROM item", in: created.dbURL)))
    }

    @Test func newPlaylistIsDatedNow() throws {
        let created = try MediaLibraryBuilder.createDatabase(songs: [song("Song")], version: .unknown, playlistName: "Mix")

        #expect(isRecent(try int("SELECT date_created FROM container WHERE name = 'Mix'", in: created.dbURL)))
    }

    @Test func importCorrectsDatesWrittenByOlderVersions() throws {
        let created = try MediaLibraryBuilder.createDatabase(songs: [song("First")], version: .unknown)
        let unixNow = Int(Date().timeIntervalSince1970)
        try run("UPDATE item SET date_added = \(unixNow)", in: created.dbURL)

        let merged = try MediaLibraryBuilder.addSongsToExistingDatabase(
            existingDbData: Data(contentsOf: created.dbURL),
            newSongs: [song("Second")]
        )

        let date = try int("SELECT date_added FROM item JOIN item_extra USING (item_pid) WHERE title = 'First'", in: merged.dbURL)
        #expect(isRecent(date))
    }

    @Test func onlySongsInMusicFoldersCanBeGhosts() throws {
        let created = try MediaLibraryBuilder.createDatabase(songs: [song("Imported")], version: .unknown)
        try run("""
            INSERT INTO base_location (base_location_id, path) VALUES (200, 'Music/Cache'), (250, 'Music/Downloads');
            INSERT INTO item (item_pid, base_location_id) VALUES (1, 200), (2, 250), (3, 3900);
            INSERT INTO item_extra (item_pid, title, location) VALUES
                (1, 'Played', 'a.m4a'), (2, 'Downloaded', 'b.movpkg'), (3, 'Ringtone', 'c.m4r');
            """, in: created.dbURL)

        var db: OpaquePointer?
        try #require(sqlite3_open(created.dbURL.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }

        #expect(Array(MediaLibraryBuilder.musicFolderLocations(db: db).values) == ["Imported.mp3"])
    }

    // MARK: - Helpers

    private func song(_ title: String) throws -> SongMetadata {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mp3")
        try Data([0]).write(to: url)
        try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: 1_500_000_000)], ofItemAtPath: url.path)
        return SongMetadata(
            localURL: url, title: title, artist: "Artist", album: "Album", genre: "Pop", year: 2020,
            durationMs: 1000, fileSize: 1, remoteFilename: "\(title).mp3"
        )
    }

    /// Music stores dates as seconds since 2001.
    private func isRecent(_ date: Int) -> Bool {
        abs(date - Int(Date().timeIntervalSinceReferenceDate)) < 60
    }

    private func run(_ sql: String, in url: URL) throws {
        var db: OpaquePointer?
        try #require(sqlite3_open(url.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK, "\(String(cString: sqlite3_errmsg(db)))")
    }

    private func int(_ sql: String, in url: URL) throws -> Int {
        var db: OpaquePointer?
        try #require(sqlite3_open(url.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        try #require(sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK)
        try #require(sqlite3_step(stmt) == SQLITE_ROW)
        return Int(sqlite3_column_int64(stmt, 0))
    }
}

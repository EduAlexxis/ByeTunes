import Foundation
import SQLite3
import CommonCrypto

// MARK: - Single-song artwork registration
// Mirrors the artwork block inside insertSongsWithExisting, extracted so callers that
// touch one existing song (like the manual metadata editor) can register brand-new
// artwork for it too, not just overwrite bytes at an artwork path that already exists.
extension MediaLibraryBuilder {
    @discardableResult
    static func registerSongArtwork(
        db: OpaquePointer?,
        itemPid: Int64,
        albumPid: Int64,
        artistPid: Int64,
        artworkBytes: Data,
        song: SongMetadata,
        version: DatabaseVersion
    ) throws -> ArtworkInfo {
        let artToken = "\(itemPid)"

        var sha1Hash = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
        let tokenData = artToken.data(using: .utf8)!
        tokenData.withUnsafeBytes { bytes in
            _ = CC_SHA1(bytes.baseAddress, CC_LONG(tokenData.count), &sha1Hash)
        }
        let hashString = sha1Hash.map { String(format: "%02x", $0) }.joined()
        let folderName = String(hashString.prefix(2))
        let fileName = String(hashString.dropFirst(2))
        let relativePath = "\(folderName)/\(fileName)"

        let colorAnalysis = colorAnalysisJSON(for: song, version: version)
        let escapedColorAnalysis = colorAnalysis.sqlEscaped
        let supportsLocalArtworkSource = version.supportsIOS264ArtworkDisplay && columnExists(db: db, tableName: "artwork_token", columnName: "primary_text_color")

        let hasVariantColumn = columnExists(db: db, tableName: "artwork", columnName: "artwork_variant_type")
        if hasVariantColumn {
            try executeSQL(db, """
                INSERT OR REPLACE INTO artwork (
                    artwork_token, artwork_source_type, relative_path, artwork_type,
                    interest_data, artwork_variant_type
                ) VALUES (
                    '\(artToken)', 1, '\(relativePath)', 1,
                    '\(escapedColorAnalysis)', 0
                )
            """)
        } else {
            try executeSQL(db, """
                INSERT OR REPLACE INTO artwork (
                    artwork_token, artwork_source_type, relative_path, artwork_type,
                    interest_data
                ) VALUES (
                    '\(artToken)', 1, '\(relativePath)', 1,
                    '\(escapedColorAnalysis)'
                )
            """)
        }

        let hasTokenVariantColumn = columnExists(db: db, tableName: "artwork_token", columnName: "artwork_variant_type")
        let tokenRows: [(Int64, Int)] = [(itemPid, 0), (albumPid, 1), (albumPid, 4), (artistPid, 2)]
        for (entityPid, entityType) in tokenRows {
            if hasTokenVariantColumn {
                try executeSQL(db, """
                    INSERT OR REPLACE INTO artwork_token (
                        artwork_token, artwork_source_type, artwork_type, entity_pid, entity_type, artwork_variant_type
                    ) VALUES (
                        '\(artToken)', 1, 1, \(entityPid), \(entityType), 0
                    )
                """)
            } else {
                try executeSQL(db, """
                    INSERT OR REPLACE INTO artwork_token (
                        artwork_token, artwork_source_type, artwork_type, entity_pid, entity_type
                    ) VALUES (
                        '\(artToken)', 1, 1, \(entityPid), \(entityType)
                    )
                """)
            }
        }

        let hasBestTokenVariantColumn = columnExists(db: db, tableName: "best_artwork_token", columnName: "artwork_variant_type")
        let bestTokenRows: [(Int64, Int)] = [(itemPid, 0), (albumPid, 1), (albumPid, 4), (artistPid, 2)]
        for (entityPid, entityType) in bestTokenRows {
            if hasBestTokenVariantColumn {
                try executeSQL(db, """
                    INSERT OR REPLACE INTO best_artwork_token (
                        entity_pid, entity_type, artwork_type, available_artwork_token, fetchable_artwork_token,
                        fetchable_artwork_source_type, artwork_variant_type
                    ) VALUES (
                        \(entityPid), \(entityType), 1, '\(artToken)', '', 0, 0
                    )
                """)
            } else {
                try executeSQL(db, """
                    INSERT OR REPLACE INTO best_artwork_token (
                        entity_pid, entity_type, artwork_type, available_artwork_token, fetchable_artwork_token,
                        fetchable_artwork_source_type
                    ) VALUES (
                        \(entityPid), \(entityType), 1, '\(artToken)', '', 0
                    )
                """)
            }
        }

        if supportsLocalArtworkSource {
            try executeSQL(db, """
                INSERT OR REPLACE INTO artwork (
                    artwork_token, artwork_source_type, relative_path, artwork_type,
                    interest_data, artwork_variant_type
                ) VALUES (
                    '\(artToken)', 300, '\(relativePath)', 6,
                    '\(escapedColorAnalysis)', 0
                )
            """)

            try executeSQL(db, """
                INSERT OR REPLACE INTO artwork_token (
                    artwork_token, artwork_source_type, artwork_type, entity_pid, entity_type, artwork_variant_type
                ) VALUES (
                    '\(artToken)', 300, 1, \(itemPid), 0, 0
                )
            """)

            try executeSQL(db, """
                INSERT OR REPLACE INTO best_artwork_token (
                    entity_pid, entity_type, artwork_type, available_artwork_token, fetchable_artwork_token,
                    fetchable_artwork_source_type, artwork_variant_type
                ) VALUES (
                    \(itemPid), 0, 1, '\(artToken)', '', 0, 0
                )
            """)

            try executeSQL(db, """
                INSERT OR REPLACE INTO artwork_token (
                    artwork_token, artwork_source_type, artwork_type, entity_pid, entity_type, artwork_variant_type
                ) VALUES (
                    '\(artToken)', 300, 6, \(albumPid), 4, 0
                )
            """)

            try executeSQL(db, """
                INSERT OR REPLACE INTO best_artwork_token (
                    entity_pid, entity_type, artwork_type, available_artwork_token, fetchable_artwork_token,
                    fetchable_artwork_source_type, artwork_variant_type
                ) VALUES (
                    \(albumPid), 4, 6, '\(artToken)', '', 0, 0
                )
            """)

            Logger.shared.log("[MediaLibraryBuilder] Added local artwork source 300 bindings for iOS 26 display (single-song registration)")
        }

        return ArtworkInfo(
            itemPid: itemPid,
            artworkHash: relativePath,
            artworkToken: artToken,
            fileSize: UInt32(artworkBytes.count)
        )
    }
}

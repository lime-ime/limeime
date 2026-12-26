/*
 *
 *  *
 *  **    Copyright 2026, The LimeIME Open Source Project
 *  **
 *  **    Project Url: http://github.com/lime-ime/limeime/
 *  **
 *  **    This program is free software: you can redistribute it and/or modify
 *  **    it under the terms of the GNU General Public License as published by
 *  **    the Free Software Foundation, either version 3 of the License, or
 *  **    (at your option) any later version.
 *  *
 *  **    This program is distributed in the hope that it will be useful,
 *  **    but WITHOUT ANY WARRANTY; without even the implied warranty of
 *  **    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 *  **    GNU General Public License for more details.
 *  *
 *  **    You should have received a copy of the GNU General Public License
 *  **    along with this program.  If not, see <http://www.gnu.org/licenses/>.
 *  *
 *
 */

import Foundation
import GRDB

final class ColdPublisher {
    private let liveColdDatabaseURL: URL
    private let appGroupBaseURL: URL

#if DEBUG
    enum Step { case snapshotIsBeingRead, isPublishing, isPublished, listIsReady }
    /// A test can stop here, so that a second thread comes in between. It can also throw, as a full disk does.
    static var testHook: ((Step) throws -> Void)?
#endif

    init(liveColdDatabaseURL: URL, appGroupBaseURL: URL) {
        self.liveColdDatabaseURL = liveColdDatabaseURL
        self.appGroupBaseURL = appGroupBaseURL
    }

    convenience init(locator: SyncDatabaseLocator = .production()) {
        self.init(liveColdDatabaseURL: locator.coldDatabaseURL,
                  appGroupBaseURL: locator.appGroupDirectory)
    }

    /// The keyboard takes the present rows of `lime.db` when it sees the new generation. There is no other file for them.
    func publish() throws {
#if DEBUG
        try Self.testHook?(.isPublishing)
#endif
        let connection = try SyncDatabaseConnection(databaseURL: liveColdDatabaseURL)
        try connection.write { try LastPublication.note(in: $0) }
#if DEBUG
        try Self.testHook?(.isPublished)
#endif
        DatabaseFile.discard(SyncPaths.oldSnapshot(appGroupBaseURL))
        postSyncSignal(.tablesUpdated)
    }
}

/// What the app published last, in `sync_meta` of its own database: the revisions and the lineage of that time. So the app knows if
/// a change still waits.
enum LastPublication {
    private static let prefix = "pub:", epochKey = "published_epoch"

    static func note(in db: Database) throws {
        try db.execute(sql: "CREATE TABLE IF NOT EXISTS sync_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL)")
        try db.execute(sql: """
            INSERT INTO sync_meta(key, value) VALUES (?, '1')
            ON CONFLICT(key) DO UPDATE SET value = CAST(CAST(value AS INTEGER) + 1 AS TEXT)
            """, arguments: [SyncMetaStore.generationKey])
        try db.execute(sql: "DELETE FROM sync_meta WHERE substr(key, 1, 4) = ? OR key = ?", arguments: [prefix, epochKey])
        try db.execute(sql: "INSERT INTO sync_meta(key, value) SELECT ? || substr(key, 5), value FROM sync_meta WHERE substr(key, 1, 4) = 'rev:'",
                       arguments: [prefix])
        try db.execute(sql: "INSERT INTO sync_meta(key, value) VALUES (?, ifnull((SELECT value FROM sync_meta WHERE key = ?), ''))",
                       arguments: [epochKey, SyncMetaStore.epochUUIDKey])
    }

    /// LIME 7 published this database already. After a restore, the lineage is another one, so this is false again.
    static func isThere(in db: Database) throws -> Bool {
        guard try db.tableExists("sync_meta"),
              let epoch = try String.fetchOne(db, sql: "SELECT value FROM sync_meta WHERE key = ?", arguments: [epochKey]) else { return false }
        return try epoch == SyncMetaStore.epochUUID(in: db) ?? ""
    }

    /// True if a table has a newer revision than the published one, or if nothing is published yet and there is something to publish.
    static func isBehind(in db: Database) throws -> Bool {
        guard try db.tableExists("sync_meta") else { return false }
        guard try isThere(in: db) else {
            return try SyncMetaStore.epochUUID(in: db) != nil || Bool.fetchOne(db, sql: """
                SELECT EXISTS(SELECT 1 FROM sync_meta WHERE substr(key, 1, 4) = 'rev:' AND CAST(value AS INTEGER) > 0)
                """) == true
        }
        return try Bool.fetchOne(db, sql: """
            SELECT EXISTS(SELECT 1 FROM sync_meta AS r LEFT JOIN sync_meta AS p ON p.key = ? || substr(r.key, 5)
            WHERE substr(r.key, 1, 4) = 'rev:' AND CAST(r.value AS INTEGER) > CAST(ifnull(p.value, 0) AS INTEGER))
            """, arguments: [prefix]) == true
    }
}

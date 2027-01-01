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

final class TableSyncEngine {
    private let appGroupBaseURL: URL
    private let hotDatabaseURL: URL
    private let dbServer: DBServer
    var beforeIncrementalAttachForTest: (() throws -> Void)?
    private let beforeColdFlushWriteForTest: (() throws -> Void)?
    private let afterColdFlushCommitForTest: (() throws -> Void)?
    private let beforeHotRebuildInstallForTest: (() throws -> Void)?

    private struct RowFence {
        let table: String
        let k1: String
        let k2: String
        let action: EditorFenceAction
        let revision: Int
    }

    private struct TableFence {
        let table: String
        let action: EditorTableFenceAction
        let revision: Int
    }

    private struct LifecycleIntent {
        let table: String
        let revision: Int
        let action: IMTableLifecycleAction
        let preserveLearning: Bool
    }

    private struct ColdSyncState {
        let marker: Bool
        let epochUUID: String?
        let generation: Int
        let revisions: [String: Int]
        let rowFences: [String: [RowFence]]
        let tableFences: [String: TableFence]
        let lifecycleIntents: [String: [LifecycleIntent]]
    }

    private struct LearningItem {
        let table: String
        let k1: String
        let k2: String
        let observedRevision: Int
        let version: Int
        let score: Int
        let baseScore: Int?
        let code3r: String?
        let isRelated: Bool
    }

    private enum FlushAbort: Error {
        case markerOrEpochRejected
    }

    init(appGroupBaseURL: URL,
         hotDatabaseURL: URL,
         dbServer: DBServer = .shared,
         beforeColdFlushWriteForTest: (() throws -> Void)? = nil,
         afterColdFlushCommitForTest: (() throws -> Void)? = nil,
         beforeHotRebuildInstallForTest: (() throws -> Void)? = nil) {
        self.appGroupBaseURL = appGroupBaseURL
        self.hotDatabaseURL = hotDatabaseURL
        self.dbServer = dbServer
        self.beforeColdFlushWriteForTest = beforeColdFlushWriteForTest
        self.afterColdFlushCommitForTest = afterColdFlushCommitForTest
        self.beforeHotRebuildInstallForTest = beforeHotRebuildInstallForTest
    }

    convenience init(locator: SyncDatabaseLocator = .production(),
                     dbServer: DBServer = .shared) {
        self.init(appGroupBaseURL: locator.appGroupDirectory,
                  hotDatabaseURL: locator.hotDatabaseURL,
                  dbServer: dbServer)
    }

    /// Returns `true` when a cold→hot change was applied to hot's IM data (full replace
    /// or incremental import) — the caller reloads the keyboard's IM list only then.
    /// `hasFullAccess` gates the App Group **writers** (backup snapshot / editor receipt):
    /// those are FA-on operations, so a stale request never triggers an FA-off write.
    @discardableResult
    func scanAndApply(hasFullAccess: Bool = true) throws -> Bool {
        // The check is inside too, so a second takeover of the same snapshot finds nothing to do.
        try dbServer.alone {
            let applied = try scanAndApplyAlone(hasFullAccess: hasFullAccess)
            if applied { dbServer.contentChanged() }
            return applied
        }
    }

    private func scanAndApplyAlone(hasFullAccess: Bool) throws -> Bool {
        let applied: Bool
        do {
            applied = try applyColdChanges(hasFullAccess: hasFullAccess)
        } catch {
            if hasFullAccess { refuseBackupRequest(because: error) }
            throw error
        }
        // Only now, because a backup right after a restore must have the restored data.
        if hasFullAccess {
            do {
                try processBackupExportRequestIfNeeded()
            } catch {
                refuseBackupRequest(because: error)
            }
        }
        return applied
    }

    private func applyColdChanges(hasFullAccess: Bool) throws -> Bool {
        try applyColdChanges(hasFullAccess: hasFullAccess, retrySnapshotChange: true)
    }

    private func applyColdChanges(hasFullAccess: Bool, retrySnapshotChange: Bool) throws -> Bool {
        let rebuiltHot = try ensureHotDatabaseUsable(hasFullAccess: hasFullAccess)
        guard try hotDatabaseState() == .usable else { return false }

        let coldSnapshotURL = SyncPaths.coldDB(appGroupBaseURL)
        guard FileManager.default.fileExists(atPath: coldSnapshotURL.path) else {
            // No cold snapshot yet (fresh keyboard / App Group unavailable) → nothing to
            // sync; the keyboard reads its bundled-default `im` (or the last `im.json`, §1.5).
            if hasFullAccess {
                _ = try flushPendingLearning(hasFullAccess: true)
            }
            return rebuiltHot
        }

        let coldMeta = try SyncMetaStore(databaseURL: coldSnapshotURL)
        let hotMeta = try SyncMetaStore(databaseURL: hotDatabaseURL)
        let coldEpoch = try coldMeta.epochUUID()
        let coldGeneration = try coldMeta.generation()
        // Is cold's lineage already applied to hot? hot.epoch_uuid is hot's OWN identity — a
        // random value at bootstrap (ensureKeyboardHotDatabase), or cold's epoch after a
        // completed full-replace copy — so it is NOT a reliable applied-marker on its own: an
        // install-only cold has no epoch_uuid (nil), and a hot that synced incrementally keeps
        // its bootstrap epoch, so coldEpoch(nil) != hotEpoch(bootstrap) would falsely read as a
        // NEW lineage and full-replace (clearing pending inboxes, wiping hot). The decoupled
        // applied_epoch marker records the applied cold epoch (nil for an install-only lineage)
        // — nil == nil → converged. hot.epoch_uuid is kept only as a fast-path so a completed
        // restore copy is not re-copied when its applied_epoch stamp was interrupted (§1.2).
        // Applied when EITHER marker matches cold.
        let appliedEpoch = try hotMeta.appliedEpoch()
        let hotEpoch = try hotMeta.epochUUID()
        let appliedGeneration = try hotMeta.appliedGeneration()
        let epochApplied = coldEpoch == appliedEpoch || coldEpoch == hotEpoch
        let transitioned: Bool
        do {
            transitioned = epochApplied
                ? try runLegacyTransitionIfNeeded(from: coldSnapshotURL,
                                                  expectedEpoch: coldEpoch,
                                                  expectedGeneration: coldGeneration)
                : false
        } catch TableSyncEngineError.coldSnapshotChanged {
            guard retrySnapshotChange else { throw TableSyncEngineError.coldSnapshotChanged }
            return try applyColdChanges(hasFullAccess: hasFullAccess, retrySnapshotChange: false)
        }

        if epochApplied, coldGeneration == appliedGeneration {
            if hasFullAccess {
                _ = try flushPendingLearning(hasFullAccess: true)
            }
            return rebuiltHot || transitioned
        }

        if !epochApplied {
            // Different lineage (a restore stamps a fresh non-nil epoch) → wholesale full
            // replace. The whole-file swap carries cold's epoch_uuid into hot (self-marking);
            // also stamp applied_epoch so an install-only (nil-epoch) cold is not re-read as a
            // new lineage next scan. An interrupted copy leaves hot on its old epoch and
            // re-applies here; a completed copy matches above via hot.epoch_uuid — no re-copy.
            try dbServer.replaceDatabaseFromSnapshot(coldSnapshotURL)
            let refreshedHotMeta = try SyncMetaStore(databaseURL: hotDatabaseURL)
            // The snapshot path can change while the whole-file copy is being prepared.
            // Mark exactly the lineage and generation carried by the installed copy.
            let copiedEpoch = try refreshedHotMeta.epochUUID()
            let copiedGeneration = try refreshedHotMeta.generation()
            try Self.stampAppliedEpoch(copiedEpoch, on: refreshedHotMeta)
            try refreshedHotMeta.setAppliedGeneration(copiedGeneration)
            try markLegacyTransitionDone(in: hotDatabaseURL)
            // `im` is not synced into hot; the keyboard reads it from `im.json` (§1.5), which
            // the app republishes on restore. Hot's own `im` table rides along in the whole-file
            // swap but is no longer read on the keyboard side.
            if hasFullAccess {
                _ = try flushPendingLearning(hasFullAccess: true)
            }
            return true
        }

        // Same lineage (applied), generation moved → per-table incremental reconcile.
        // (`im` is not synced here — it is read from `im.json`, §1.5.)
        do {
            try applyIncremental(from: coldSnapshotURL,
                                 expectedEpoch: coldEpoch,
                                 expectedGeneration: coldGeneration)
        } catch TableSyncEngineError.coldSnapshotChanged {
            guard retrySnapshotChange else { throw TableSyncEngineError.coldSnapshotChanged }
            return try applyColdChanges(hasFullAccess: hasFullAccess, retrySnapshotChange: false)
        }
        try Self.stampAppliedEpoch(coldEpoch, on: hotMeta)
        try hotMeta.setAppliedGeneration(coldGeneration)
        if hasFullAccess {
            _ = try flushPendingLearning(hasFullAccess: true)
        }
        return true
    }

    /// Record the applied cold epoch on hot. A nil cold epoch (install-only lineage) removes
    /// the marker so `nil == nil` reads as converged on the next scan.
    private static func stampAppliedEpoch(_ epoch: String?, on meta: SyncMetaStore) throws {
        if let epoch {
            try meta.setAppliedEpoch(epoch)
        } else {
            try meta.removeValue(forKey: SyncMetaStore.appliedEpochKey)
        }
    }

    private func ensureHotDatabaseUsable(hasFullAccess: Bool) throws -> Bool {
        guard try hotDatabaseState() != .usable, hasFullAccess else { return false }
        return try rebuildHotFromLiveCold()
    }

    private enum HotDatabaseState {
        case usable, missing, damaged
    }

    /// Only a damaged database may be replaced. If it is busy or cannot be read just now, this throws, because
    /// it may have learned words that the app does not have yet.
    private func hotDatabaseState() throws -> HotDatabaseState {
        guard FileManager.default.fileExists(atPath: hotDatabaseURL.path) else { return .missing }
        do {
            try DatabaseFile.checkIntact(hotDatabaseURL)
            return .usable
        } catch let error as DatabaseError where DatabaseFile.isDamage(error) {
            return .damaged
        } catch DBServerError.unusableBackup {
            return .damaged
        }
    }

    private func rebuildHotFromLiveCold() throws -> Bool {
        let liveColdURL = appGroupBaseURL.appendingPathComponent(SyncDatabaseLocator.databaseName)
        guard FileManager.default.fileExists(atPath: liveColdURL.path) else { return false }

        for _ in 0..<3 {
            let tempURL = hotDatabaseURL.deletingLastPathComponent()
                .appendingPathComponent(".hot-rebuild.\(UUID().uuidString).limedb.tmp")
            defer { Self.discardSQLiteFileSet(tempURL) }

            try FileManager.default.createDirectory(
                at: hotDatabaseURL.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            let liveConnection = try SyncDatabaseConnection(databaseURL: liveColdURL)
            try liveConnection.writeWithoutTransaction { db in
                try db.execute(sql: "VACUUM INTO ?", arguments: [tempURL.path])
            }

            let capturedEpoch: String?
            let capturedGeneration: Int
            do {
                let tempMeta = try SyncMetaStore(databaseURL: tempURL)
                capturedEpoch = try tempMeta.epochUUID()
                capturedGeneration = try tempMeta.generation()
                try Self.stampAppliedEpoch(capturedEpoch, on: tempMeta)
                try tempMeta.setAppliedGeneration(capturedGeneration)
            }
            try initializeRecoveredHotMetadata(tempURL)
            try Self.prepareCopiedRemovalEdits(at: tempURL)

            try beforeHotRebuildInstallForTest?()
            let liveEpoch = try SyncMetaStore(databaseURL: liveColdURL).epochUUID()
            guard liveEpoch == capturedEpoch else { continue }

            try dbServer.replaceDamagedDatabase(hotDatabaseURL, with: tempURL)
            return true
        }
        throw TableSyncEngineError.hotRebuildEpochChanged
    }

    private func initializeRecoveredHotMetadata(_ databaseURL: URL) throws {
        let connection = try SyncDatabaseConnection(databaseURL: databaseURL)
        try connection.write { db in
            try Self.ensureLearnOutbox(in: db)
            try db.execute(sql: "DELETE FROM learn_outbox")
            try db.execute(sql: """
                INSERT INTO sync_meta(key, value) VALUES ('legacy_transition_done', '1')
                ON CONFLICT(key) DO UPDATE SET value = excluded.value
                """)
        }
    }

    private func markLegacyTransitionDone(in databaseURL: URL) throws {
        let connection = try SyncDatabaseConnection(databaseURL: databaseURL)
        try connection.write { db in
            try db.execute(sql: """
                INSERT INTO sync_meta(key, value) VALUES ('legacy_transition_done', '1')
                ON CONFLICT(key) DO UPDATE SET value = excluded.value
                """)
        }
    }

    private static func discardSQLiteFileSet(_ databaseURL: URL) {
        for url in sqliteFileSet(for: databaseURL) {
            do {
                try FileManager.default.removeItem(at: url)
            } catch {
            }
        }
    }

    private static func sqliteFileSet(for databaseURL: URL) -> [URL] {
        [
            databaseURL,
            URL(fileURLWithPath: databaseURL.path + "-wal"),
            URL(fileURLWithPath: databaseURL.path + "-shm")
        ]
    }

    private func processBackupExportRequestIfNeeded() throws {
        let requestURL = SyncPaths.exportRequest(appGroupBaseURL)
        guard FileManager.default.fileExists(atPath: requestURL.path) else { return }

        let request = try JSONDecoder().decode(ExportRequest.self,
                                               from: Data(contentsOf: requestURL))
        guard request.expiresAt >= Date().timeIntervalSince1970 else {
            try? FileManager.default.removeItem(at: requestURL)
            return
        }

        let snapshotURL = SyncPaths.backupSnapshot(appGroupBaseURL)
        let tempURL = SyncPaths.outboxDir(appGroupBaseURL)
            .appendingPathComponent(".backup.\(UUID().uuidString).limedb.tmp")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let connection = try SyncDatabaseConnection(databaseURL: hotDatabaseURL)
        try connection.writeWithoutTransaction { db in
            try db.execute(sql: "VACUUM INTO ?", arguments: [tempURL.path])
        }
        try Self.renameReplacing(tempURL, with: snapshotURL)

        // §1.8: keyboard-owned hamburger prefs live in the extension's own
        // container, not this hot DB. Backup is the one FA-on moment the keyboard may write
        // the App Group, so flush them to cold now — the app's preference sidecar then
        // captures the CURRENT values, not cold's stale copy.
        flushHotPrefsToColdForBackup()

        let epoch = try SyncMetaStore(databaseURL: hotDatabaseURL).epochUUID() ?? ""
        let receipt = ExportReceipt(requestUUID: request.requestUUID,
                                    epochUUID: epoch,
                                    at: Date().timeIntervalSince1970)
        try atomicWrite(try JSONEncoder().encode(receipt),
                        to: SyncPaths.receipt(appGroupBaseURL))
        try? FileManager.default.removeItem(at: requestURL)
    }

    /// Tells the app at once that there is no backup. An old snapshot must not look like a new one.
    private func refuseBackupRequest(because error: Error) {
        let requestURL = SyncPaths.exportRequest(appGroupBaseURL)
        guard let data = try? Data(contentsOf: requestURL) else { return }
        NSLog("TableSyncEngine: no backup: \(error)")
        try? FileManager.default.removeItem(at: SyncPaths.backupSnapshot(appGroupBaseURL))
        if let request = try? JSONDecoder().decode(ExportRequest.self, from: data),
           let receipt = try? JSONEncoder().encode(ExportReceipt(requestUUID: request.requestUUID, epochUUID: "",
                                                                 at: Date().timeIntervalSince1970, failed: true)) {
            try? atomicWrite(receipt, to: SyncPaths.receipt(appGroupBaseURL))
        }
        try? FileManager.default.removeItem(at: requestURL)
    }

    /// §1.8: copy the active device profile's keyboard-owned prefs from the extension's own container
    /// (`UserDefaults.standard`) to the App Group (cold) so a backup's preference sidecar
    /// captures current values. Runs only inside the FA-on backup handshake — the one time
    /// the keyboard may write the App Group.
    private func flushHotPrefsToColdForBackup() {
        let hot = UserDefaults.standard
        guard let cold = UserDefaults(suiteName: LIMEPreferenceManager.suiteName) else { return }
        // Issue #169: flush only the active device-class geometry profile. The cold
        // store keeps the other profile dormant; a phone must never rewrite iPad
        // split/numpad values, and an iPad must never rewrite phone values.
        var keys = ["han_convert_option"]
        switch hot.string(forKey: "keyboard_geometry_profile") {
        case "phone":
            keys += ["phone_portrait_keyboard_mode", "phone_landscape_split"]
        case "tablet":
            keys += ["split_keyboard_mode", "numpad_anchor"]
        default:
            break
        }
        for key in keys {
            if let value = hot.object(forKey: key) { cold.set(value, forKey: key) }
        }
        if let activeIM = hot.string(forKey: "active_im"), !activeIM.isEmpty {
            cold.set(activeIM, forKey: "active_im")
        }
        for (key, value) in hot.dictionaryRepresentation() where key.hasSuffix("_im_reverselookup") {
            cold.set(value, forKey: key)
        }
    }

    private func runLegacyTransitionIfNeeded(from coldSnapshotURL: URL,
                                             expectedEpoch: String?,
                                             expectedGeneration: Int) throws -> Bool {
        guard try !hotLegacyTransitionDone() else { return false }
        let connection = try SyncDatabaseConnection(databaseURL: hotDatabaseURL)
        try connection.writeWithoutTransaction { db in
            try db.execute(sql: "ATTACH DATABASE ? AS cold_snapshot",
                           arguments: [coldSnapshotURL.path])
        }
        defer {
            do {
                try connection.writeWithoutTransaction { db in
                    try db.execute(sql: "DETACH DATABASE cold_snapshot")
                }
            } catch {
                NSLog("TableSyncEngine: legacy transition detach failed: %@", error.localizedDescription)
            }
        }

        let coldState = try readColdSyncState(attachedTo: connection)
        guard coldState.epochUUID == expectedEpoch,
              coldState.generation == expectedGeneration else {
            throw TableSyncEngineError.coldSnapshotChanged
        }
        let coldRevisions = coldState.revisions
        let hotRevisions = try revisions(in: hotDatabaseURL)
        let tables = Set(coldRevisions.keys).union(hotRevisions.keys).sorted()
        var changedHotData = false
        try connection.write { db in
            try Self.ensureSyncMeta(in: db)
            for table in tables where Self.isSafeTableName(table) {
                guard try Self.isEditorManagedTransitionTable(table, in: db) else { continue }
                let hotRevision = hotRevisions[table] ?? 0
                let coldRevision = coldRevisions[table] ?? 0
                if Self.hasTransitionFence(table: table,
                                           hotRevision: hotRevision,
                                           coldRevision: coldRevision,
                                           state: coldState) {
                    continue
                }
                if coldRevision != hotRevision {
                    if coldRevisions[table] != nil,
                       try Self.tableExists(table, schema: "cold_snapshot", in: db) {
                        try Self.copy(table, fromSchema: "cold_snapshot", in: db)
                        try Self.upsertMeta("rev:\(table)", value: String(coldRevision), in: db)
                    } else {
                        try Self.drop(table, in: db)
                        try Self.deleteMeta("rev:\(table)", in: db)
                    }
                    try Self.deleteOutbox(table: table, in: db)
                    changedHotData = true
                } else {
                    try Self.seedLegacyLearningDiff(table: table,
                                                    observedRevision: hotRevision,
                                                    in: db)
                }
            }
            try Self.upsertMeta("legacy_transition_done", value: "1", in: db)
        }
        return changedHotData
    }

    private func applyIncremental(from coldSnapshotURL: URL,
                                  expectedEpoch: String?,
                                  expectedGeneration: Int) throws {
        // An empty `tables` set (a metadata-only edit bumps `generation`, not any per-table
        // `rev`) just no-ops the loop below; the caller still stamps `applied_generation` and
        // returns true, so the keyboard rebuilds and re-reads `im.json` (§1.5).

        let connection = try SyncDatabaseConnection(databaseURL: hotDatabaseURL)

        try beforeIncrementalAttachForTest?()
        // Attach the cold snapshot ONCE for the whole loop. Per-table ATTACH/DETACH on
        // the shared connection is unsafe: a DETACH issued inside GRDB's write
        // transaction fails silently, leaving `cold_snapshot` attached, so the NEXT
        // changed table's ATTACH throws "database cold_snapshot is already in use" and
        // aborts the entire sync whenever 2+ tables changed at once (e.g. installing two
        // IMs). Attach outside a transaction, reuse it across iterations, detach once.
        try connection.writeWithoutTransaction { db in
            try db.execute(sql: "ATTACH DATABASE ? AS cold_snapshot",
                           arguments: [coldSnapshotURL.path])
        }
        defer {
            try? connection.writeWithoutTransaction { db in
                try? db.execute(sql: "DETACH DATABASE cold_snapshot")
            }
        }

        let coldState = try readColdSyncState(attachedTo: connection)
        guard coldState.epochUUID == expectedEpoch,
              coldState.generation == expectedGeneration else {
            throw TableSyncEngineError.coldSnapshotChanged
        }
        let coldRevisions = coldState.revisions
        let hotRevisions = try revisions(in: hotDatabaseURL)
        let tables = Set(coldRevisions.keys).union(hotRevisions.keys).sorted()
        var firstError: Error?
        for table in tables where Self.isSafeTableName(table) {
            if coldState.marker {
                do {
                    try applyFencedTable(table,
                                         coldRevision: coldRevisions[table],
                                         hotRevision: hotRevisions[table] ?? 0,
                                         state: coldState,
                                         connection: connection)
                } catch {
                    // Each table has its own transaction, so this one is unchanged and the others can still arrive.
                    NSLog("TableSyncEngine: \(table) is not taken over: \(error)")
                    firstError = firstError ?? error
                }
                continue
            }

            guard let coldRevision = coldRevisions[table] else {
                try connection.write { db in
                    try Self.drop(table, in: db)
                    try Self.deleteMeta("rev:\(table)", in: db)
                    // A5: the dropped table's pending learning is undeliverable — clear
                    // it in the same transaction. capturePendingLearning skips rows whose
                    // table is gone while pendingLearningCount still counts them, so a
                    // leftover row would keep the A2 gate locked forever.
                    try Self.deleteOutbox(table: table, in: db)
                }
                continue
            }
            guard coldRevision != hotRevisions[table] else { continue }

            try connection.write { db in
                guard try Self.tableExists(table, schema: "cold_snapshot", in: db) else {
                    try Self.drop(table, in: db)
                    try Self.deleteMeta("rev:\(table)", in: db)
                    try Self.deleteOutbox(table: table, in: db)   // A5, as above
                    return
                }
                try Self.copy(table, fromSchema: "cold_snapshot", in: db)
                // A6: the wholesale copy can remove a hot-only learned row while its
                // outbox entry survives — clear uncapturable entries in the same
                // transaction (same rationale as the A5 drop-site cleanup above).
                try Self.deleteUncapturableOutbox(table: table, in: db)
                try Self.upsertMeta("rev:\(table)", value: String(coldRevision), in: db)
            }
        }

        // For the new tables, and for a keyboard that has its tables from an older version. This runs only after a change
        // in the app, when the keyboard writes anyway. Each index has its own transaction after the rows are saved: a
        // search works without it, so a full storage or another error does not fail the synchronization.
        for table in Set(tables).union(LimeDB.tablesShippedWithoutIndex) where Self.isSafeTableName(table) {
            try? connection.write { try LimeDB.ensureCodeIndexes(table, in: $0) }
        }

        // The caller then does not note this generation, so the next scan tries the missing table again. It also
        // makes no backup and hands over no learned words, because both need all tables.
        if let firstError { throw firstError }

        // §1.5: `im` is NOT synced into hot. It is app-published as `im.json` and read by the
        // keyboard directly (no mirror, no cold-DB open). A metadata-only edit changes no
        // per-table `rev`, so `tables` is empty and this loop no-ops — but the caller still
        // stamps `applied_generation` and returns true, so the runtime rebuild re-reads the
        // fresh `im.json`. The old wholesale hot `im` mirror is gone.
    }

    // Publication replaces the file by rename. Fences and rows must come
    // from the same attachment even if a new snapshot arrives in between.
    private func readColdSyncState(attachedTo connection: SyncDatabaseConnection) throws -> ColdSyncState {
        try connection.read { db in
            let marker = try String.fetchOne(db,
                                             sql: "SELECT value FROM cold_snapshot.sync_meta WHERE key = 'editor_fence_protocol'") == "1"
            let epochUUID = try String.fetchOne(db,
                                                sql: "SELECT value FROM cold_snapshot.sync_meta WHERE key = ?",
                                                arguments: [SyncMetaStore.epochUUIDKey])
            let generationRaw = try String.fetchOne(db,
                                                    sql: "SELECT value FROM cold_snapshot.sync_meta WHERE key = ?",
                                                    arguments: [SyncMetaStore.generationKey])
            let generation = generationRaw.flatMap(Int.init) ?? 0
            let revisionRows = try Row.fetchAll(db, sql: """
                SELECT key, value FROM cold_snapshot.sync_meta WHERE key LIKE 'rev:%'
                """)
            var revisions: [String: Int] = [:]
            for row in revisionRows {
                guard let key = row["key"] as String?,
                      let raw = row["value"] as String?,
                      let revision = Int(raw) else { continue }
                revisions[String(key.dropFirst(4))] = revision
            }

            var rowFences: [String: [RowFence]] = [:]
            if try Self.tableExists("editor_fence", schema: "cold_snapshot", in: db) {
                for row in try Row.fetchAll(db, sql: """
                    SELECT tbl, k1, k2, action, revision FROM cold_snapshot.editor_fence
                    ORDER BY revision, tbl, k1, k2
                    """) {
                    guard let table = row["tbl"] as String?,
                          let k1 = row["k1"] as String?,
                          let k2 = row["k2"] as String?,
                          let actionRaw = row["action"] as String?,
                          let action = EditorFenceAction(rawValue: actionRaw),
                          let revision = row["revision"] as Int?
                    else { continue }
                    rowFences[table, default: []].append(RowFence(table: table,
                                                                  k1: k1,
                                                                  k2: k2,
                                                                  action: action,
                                                                  revision: revision))
                }
            }

            var tableFences: [String: TableFence] = [:]
            if try Self.tableExists("editor_table_fence", schema: "cold_snapshot", in: db) {
                for row in try Row.fetchAll(db, sql: """
                    SELECT tbl, action, revision FROM cold_snapshot.editor_table_fence
                    """) {
                    guard let table = row["tbl"] as String?,
                          let actionRaw = row["action"] as String?,
                          let action = EditorTableFenceAction(rawValue: actionRaw),
                          let revision = row["revision"] as Int?
                    else { continue }
                    tableFences[table] = TableFence(table: table,
                                                    action: action,
                                                    revision: revision)
                }
            }

            var lifecycleIntents: [String: [LifecycleIntent]] = [:]
            if try Self.tableExists("im_lifecycle_intent", schema: "cold_snapshot", in: db) {
                for row in try Row.fetchAll(db, sql: """
                    SELECT tbl, revision, action, preserve_learning
                    FROM cold_snapshot.im_lifecycle_intent
                    ORDER BY revision, tbl
                    """) {
                    guard let table = row["tbl"] as String?,
                          let revision = row["revision"] as Int?,
                          let actionRaw = row["action"] as String?,
                          let action = IMTableLifecycleAction(rawValue: actionRaw)
                    else { continue }
                    lifecycleIntents[table, default: []].append(LifecycleIntent(
                        table: table,
                        revision: revision,
                        action: action,
                        preserveLearning: (row["preserve_learning"] as Int? ?? 0) != 0))
                }
            }
            return ColdSyncState(marker: marker,
                                 epochUUID: epochUUID,
                                 generation: generation,
                                 revisions: revisions,
                                 rowFences: rowFences,
                                 tableFences: tableFences,
                                 lifecycleIntents: lifecycleIntents)
        }
    }

    private func applyFencedTable(_ table: String,
                                  coldRevision: Int?,
                                  hotRevision: Int,
                                  state: ColdSyncState,
                                  connection: SyncDatabaseConnection) throws {
        let targetRevision = coldRevision ?? 0
        if targetRevision < hotRevision {
            return try connection.write { db in
                try Self.replaceNewerTable(table, coldRevision: coldRevision, in: db)
            }
        }
        let tableFence = state.tableFences[table].flatMap {
            $0.revision > hotRevision && $0.revision <= targetRevision ? $0 : nil
        }
        let rowFences = (state.rowFences[table] ?? [])
            .filter { $0.revision > hotRevision && $0.revision <= targetRevision }
            .sorted { $0.revision < $1.revision }
        let lifecycleIntents = (state.lifecycleIntents[table] ?? [])
            .filter { $0.revision > hotRevision && $0.revision <= targetRevision }
            .sorted { $0.revision < $1.revision }

        guard targetRevision != hotRevision || tableFence != nil || !rowFences.isEmpty || !lifecycleIntents.isEmpty else {
            return
        }
        if tableFence == nil, rowFences.isEmpty, lifecycleIntents.isEmpty,
           try hotLegacyTransitionDone() {
            throw TableSyncEngineError.markedUnfencedRevisionGap(table)
        }

        try connection.write { db in
            if let removal = lifecycleIntents.last(where: { $0.action == .delete && $0.preserveLearning }) {
                // Even after several removals there is only one keyboard table to save.
                // A later opt-in cannot save a keyboard table discarded by the first change.
                let keepHot = lifecycleIntents.first?.preserveLearning == true
                try Self.backupForRemoval(table, after: hotRevision, through: removal.revision,
                                          keepHot: keepHot, in: db)
            }
            // An import over an installed table comes without a delete. The app's table has no learned
            // scores any more, so they are only here.
            if !lifecycleIntents.contains(where: { $0.action == .delete }),
               lifecycleIntents.contains(where: { $0.action == .install && $0.preserveLearning }) {
                try Self.addUserRecordsToBackup(table, in: db)
            }

            var tableFloor = hotRevision
            if let tableFence {
                // An import of related words always keeps what the user learned.
                try apply(tableFence, keepsPendingLearning: table == "related", in: db)
                tableFloor = tableFence.revision
            }

            // A later clear must leave the backup intact. Edits made after the
            // reinstall take precedence over whatever the backup brought back.
            for intent in lifecycleIntents where intent.action == .install && intent.preserveLearning
                && intent.revision >= tableFloor {
                try Self.restoreUserRecords(table, observedRevision: intent.revision, in: db)
            }

            for fence in rowFences where fence.revision > tableFloor {
                try apply(fence, in: db)
            }

            if let coldRevision {
                try Self.upsertMeta("rev:\(table)", value: String(coldRevision), in: db)
            } else {
                try Self.deleteMeta("rev:\(table)", in: db)
            }
        }
    }

    private func apply(_ fence: TableFence, keepsPendingLearning: Bool, in db: Database) throws {
        switch fence.action {
        case .clear:
            if try Self.tableExists(fence.table, in: db) {
                try db.execute(sql: "DELETE FROM \(Self.quotedIdentifier(fence.table))")
            }
        case .replace:
            if try Self.tableExists(fence.table, schema: "cold_snapshot", in: db) {
                let pending = keepsPendingLearning
                    ? try Self.pendingLearning(table: fence.table, in: db) : []
                try Self.copy(fence.table, fromSchema: "cold_snapshot", in: db)
                try Self.clearOutbox(table: fence.table, beforeRevision: fence.revision, in: db)
                for row in pending {
                    try Self.restorePendingLearning(row, table: fence.table,
                                                    observedRevision: fence.revision, in: db)
                }
            } else {
                try Self.drop(fence.table, in: db)
            }
        }
        try Self.clearOutbox(table: fence.table, beforeRevision: fence.revision, in: db)
    }

    /// The app counts only up. If its number is lower, it has an older database again, for example after a
    /// restore that LIME 6.1.38 could not finish. Its changes would never arrive here, because they have old numbers.
    /// So the table of the app counts, together with the words that were learned here and are missing there.
    private static func replaceNewerTable(_ table: String, coldRevision: Int?, in db: Database) throws {
        let revision = coldRevision ?? 0
        let isInApp = try tableExists(table, schema: "cold_snapshot", in: db)
        let isEmptyInApp = try !isInApp || Int.fetchOne(db, sql: """
            SELECT 1 FROM cold_snapshot.\(quotedIdentifier(table)) LIMIT 1
            """) == nil
        var learned: [Row] = []
        if table != "related", isEmptyInApp {
            // Without its table, an input method must not come back with a few words. An import can bring them back.
            try addUserRecordsToBackup(table, in: db)
        } else if isInApp {
            learned = try learnedOnlyHere(table, in: db)
        }

        if isInApp {
            try copy(table, fromSchema: "cold_snapshot", in: db)
        } else {
            try drop(table, in: db)
        }
        try deleteOutbox(table: table, in: db)
        for row in learned {
            if table == "related" {
                try restorePendingLearning(row, table: table, observedRevision: revision, in: db)
            } else {
                let code: String = row["k1"], word: String = row["k2"]
                try updateOrInsertMapping(table: table, code: code, word: word, score: row["score"], in: db)
                try upsertOutbox(table: table, k1: code, k2: word, observedRevision: revision, in: db)
            }
        }

        if let coldRevision {
            try upsertMeta("rev:\(table)", value: String(coldRevision), in: db)
        } else {
            try deleteMeta("rev:\(table)", in: db)
        }
    }

    /// The words with a higher learned score than in the app
    private static func learnedOnlyHere(_ table: String, in db: Database) throws -> [Row] {
        guard try tableExists(table, in: db) else { return [] }
        let key = keyColumns(for: table)
        let k1 = quotedIdentifier(key.k1), k2 = quotedIdentifier(key.k2)
        // A join, because SQLite makes an index for it if the table has none. A large table would take minutes otherwise.
        return try Row.fetchAll(db, sql: """
            SELECT hot.\(k1) AS k1, hot.\(k2) AS k2, MAX(hot.score) AS score, hot.basescore
            FROM \(quotedIdentifier(table)) hot
            LEFT JOIN cold_snapshot.\(quotedIdentifier(table)) cold ON cold.\(k1) = hot.\(k1) AND cold.\(k2) = hot.\(k2)
            WHERE hot.score > 0 AND hot.\(k1) <> '' AND hot.\(k2) <> ''
            GROUP BY hot.\(k1), hot.\(k2)
            HAVING MAX(hot.score) > MAX(IFNULL(cold.score, 0))
            """)
    }

    /// The related words that this keyboard has learned and the app does not have yet
    private static func pendingLearning(table: String, in db: Database) throws -> [Row] {
        guard try tableExists("learn_outbox", in: db), try tableExists(table, in: db) else { return [] }
        let key = keyColumns(for: table)
        return try Row.fetchAll(db, sql: """
            SELECT o.k1, o.k2, MAX(t.score) AS score, t.basescore
            FROM learn_outbox o JOIN \(quotedIdentifier(table)) t
              ON t.\(quotedIdentifier(key.k1)) = o.k1 AND t.\(quotedIdentifier(key.k2)) = o.k2
            WHERE o.tbl = ?
            GROUP BY o.k1, o.k2
            """, arguments: [table])
    }

    /// The higher learned score wins. The row goes to the app with the next flush.
    private static func restorePendingLearning(_ row: Row, table: String,
                                               observedRevision: Int, in db: Database) throws {
        let k1: String = row["k1"], k2: String = row["k2"], score = row["score"] as Int? ?? 0
        let key = keyColumns(for: table)
        try db.execute(sql: """
            UPDATE \(quotedIdentifier(table)) SET score = MAX(IFNULL(score, 0), ?)
            WHERE \(quotedIdentifier(key.k1)) = ? AND \(quotedIdentifier(key.k2)) = ?
            """, arguments: [score, k1, k2])
        if db.changesCount == 0 {
            try db.execute(sql: """
                INSERT INTO \(quotedIdentifier(table))
                    (\(quotedIdentifier(key.k1)), \(quotedIdentifier(key.k2)), score, basescore)
                VALUES (?, ?, ?, ?)
                """, arguments: [k1, k2, score, row["basescore"] as Int? ?? 0])
        }
        try upsertOutbox(table: table, k1: k1, k2: k2, observedRevision: observedRevision, in: db)
    }

    private func apply(_ fence: RowFence, in db: Database) throws {
        switch fence.action {
        case .delete:
            try Self.deleteRows(table: fence.table, k1: fence.k1, k2: fence.k2, in: db)
            try Self.deleteOutbox(table: fence.table, k1: fence.k1, k2: fence.k2, in: db)
        case .upsert:
            try Self.upsertRowsFromColdSnapshot(table: fence.table, k1: fence.k1, k2: fence.k2, in: db)
            try Self.deleteOutbox(table: fence.table, k1: fence.k1, k2: fence.k2, in: db)
        }
    }

    private func hotLegacyTransitionDone() throws -> Bool {
        let connection = try SyncDatabaseConnection(databaseURL: hotDatabaseURL)
        return try connection.read { db in
            guard try Self.tableExists("sync_meta", in: db) else { return false }
            return try String.fetchOne(db,
                                       sql: "SELECT value FROM sync_meta WHERE key = 'legacy_transition_done'") == "1"
        }
    }

    private static func ensureSyncMeta(in db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS sync_meta (
                key TEXT PRIMARY KEY,
                value TEXT
            )
            """)
    }

    private static func hasTransitionFence(table: String,
                                           hotRevision: Int,
                                           coldRevision: Int,
                                           state: ColdSyncState) -> Bool {
        if let tableFence = state.tableFences[table],
           tableFence.revision > hotRevision,
           tableFence.revision <= coldRevision {
            return true
        }
        if (state.rowFences[table] ?? []).contains(where: {
            $0.revision > hotRevision && $0.revision <= coldRevision
        }) {
            return true
        }
        return (state.lifecycleIntents[table] ?? []).contains {
            $0.revision > hotRevision && $0.revision <= coldRevision
        }
    }

    private static func isEditorManagedTransitionTable(_ table: String, in db: Database) throws -> Bool {
        if table == "related" {
            return try tableHasColumns(table, ["pword", "cword"], schema: nil, in: db)
                || tableHasColumns(table, ["pword", "cword"], schema: "cold_snapshot", in: db)
        }
        return try tableHasColumns(table, ["code", "word"], schema: nil, in: db)
            || tableHasColumns(table, ["code", "word"], schema: "cold_snapshot", in: db)
    }

    private static func tableHasColumns(_ table: String,
                                        _ required: [String],
                                        schema: String?,
                                        in db: Database) throws -> Bool {
        guard try tableExists(table, schema: schema, in: db) else { return false }
        let existing = Set(try columns(in: table, schema: schema, db: db))
        return required.allSatisfy { existing.contains($0) }
    }

    private static func keyColumns(for table: String) -> (k1: String, k2: String) {
        table == "related" ? ("pword", "cword") : ("code", "word")
    }

    private static func liveKeyPredicate(table: String, alias: String? = nil) -> String {
        let key = keyColumns(for: table)
        let prefix = alias.map { "\($0)." } ?? ""
        let sentinel = table == "related" ? "\(prefix)\(quotedIdentifier(key.k2)) IS NOT NULL" : "\(prefix)\(quotedIdentifier(key.k2)) IS NOT NULL"
        return "\(prefix)\(quotedIdentifier(key.k1)) = ? AND \(prefix)\(quotedIdentifier(key.k2)) = ? AND \(sentinel)"
    }

    private static func deleteRows(table: String, k1: String, k2: String, in db: Database) throws {
        guard try tableExists(table, in: db) else { return }
        try db.execute(sql: """
            DELETE FROM \(quotedIdentifier(table))
            WHERE \(liveKeyPredicate(table: table))
            """, arguments: [k1, k2])
    }

    private static func deleteOutbox(table: String, k1: String, k2: String, in db: Database) throws {
        guard try tableExists("learn_outbox", in: db) else { return }
        try db.execute(sql: """
            DELETE FROM learn_outbox
            WHERE tbl = ? AND k1 = ? AND k2 = ?
            """, arguments: [table, k1, k2])
    }

    private static func deleteOutbox(table: String, in db: Database) throws {
        guard try tableExists("learn_outbox", in: db) else { return }
        try db.execute(sql: "DELETE FROM learn_outbox WHERE tbl = ?", arguments: [table])
    }

    /// A5/A6: delete outbox entries that can never be captured — unsafe table name,
    /// missing hot table, or a logical key with no matching hot row (capture's exact
    /// skip conditions). Capture skips them while pendingLearningCount counts them, so
    /// a stranded entry would keep the relay-reported pend above zero forever.
    private static func deleteUncapturableOutbox(table: String, in db: Database) throws {
        guard try tableExists("learn_outbox", in: db) else { return }
        guard isSafeTableName(table), try tableExists(table, in: db) else {
            try deleteOutbox(table: table, in: db)
            return
        }
        let key = keyColumns(for: table)
        try db.execute(sql: """
            DELETE FROM learn_outbox
            WHERE tbl = ? AND NOT EXISTS (
                SELECT 1 FROM \(quotedIdentifier(table)) t
                WHERE t.\(quotedIdentifier(key.k1)) = learn_outbox.k1
                  AND t.\(quotedIdentifier(key.k2)) = learn_outbox.k2
                  AND t.\(quotedIdentifier(key.k2)) IS NOT NULL
            )
            """, arguments: [table])
    }

    private static func clearOutbox(table: String, beforeRevision revision: Int, in db: Database) throws {
        guard try tableExists("learn_outbox", in: db) else { return }
        try db.execute(sql: """
            DELETE FROM learn_outbox
            WHERE tbl = ? AND observed_rev < ?
            """, arguments: [table, revision])
    }

    private static func upsertRowsFromColdSnapshot(table: String,
                                                   k1: String,
                                                   k2: String,
                                                   in db: Database) throws {
        guard try tableExists(table, schema: "cold_snapshot", in: db) else {
            try deleteRows(table: table, k1: k1, k2: k2, in: db)
            return
        }
        if try !tableExists(table, in: db),
           let createSQL = try String.fetchOne(db, sql: """
                SELECT sql FROM cold_snapshot.sqlite_master
                WHERE type='table' AND name=?
                """, arguments: [table]) {
            try db.execute(sql: createSQL)
        }
        try deleteRows(table: table, k1: k1, k2: k2, in: db)

        let hotColumns = Set(try columns(in: table, schema: nil, db: db))
        let coldColumns = try columns(in: table, schema: "cold_snapshot", db: db)
            .filter { $0 != "_id" && hotColumns.contains($0) }
        guard !coldColumns.isEmpty else { return }
        let columnList = coldColumns.map(quotedIdentifier).joined(separator: ", ")
        let key = keyColumns(for: table)
        try db.execute(sql: """
            INSERT INTO \(quotedIdentifier(table)) (\(columnList))
            SELECT \(columnList)
            FROM cold_snapshot.\(quotedIdentifier(table))
            WHERE \(quotedIdentifier(key.k1)) = ?
              AND \(quotedIdentifier(key.k2)) = ?
              AND \(quotedIdentifier(key.k2)) IS NOT NULL
            """, arguments: [k1, k2])
    }

    private static func backupUserRecords(_ table: String, in db: Database) throws {
        guard try tableExists(table, in: db) else { return }
        let backup = quotedIdentifier(table + "_user")
        try db.execute(sql: "DROP TABLE IF EXISTS \(backup)")
        try db.execute(sql: """
            CREATE TABLE \(backup) AS
            SELECT * FROM \(quotedIdentifier(table))
            WHERE word IS NOT NULL AND score > 0
            ORDER BY score DESC
            """)
    }

    /// Like `backupUserRecords`, but keeps an older backup that was not restored yet.
    private static func addUserRecordsToBackup(_ table: String, in db: Database) throws {
        guard try tableExists(table + "_user", in: db) else { return try backupUserRecords(table, in: db) }
        guard try tableExists(table, in: db) else { return }
        // The restore takes them in this order, so the present score wins.
        try db.execute(sql: """
            INSERT INTO \(quotedIdentifier(table + "_user")) (code, word, score)
            SELECT code, word, score FROM \(quotedIdentifier(table))
            WHERE word IS NOT NULL AND score > 0
            """)
    }

    /// #396: only edits the keyboard missed override its learning. A delete or a score
    /// reduced to zero removes the old key without adding it back to the backup.
    private static func backupForRemoval(_ table: String, after hotRevision: Int,
                                         through removal: Int, keepHot: Bool, in db: Database) throws {
        guard try tableExists("im_removal_edit", schema: "cold_snapshot", in: db) else {
            if keepHot { try addUserRecordsToBackup(table, in: db) }
            return
        }
        let backup = quotedIdentifier(table + "_user")
        let arguments: StatementArguments = [table, hotRevision, removal]
        // Deletions and zeroes may leave no learning item to acknowledge.
        // Commit a revision-only receipt with the backup and the clear.
        try upsertMeta("removed:\(table)", value: String(removal), in: db)
        // Even an edit already received by the keyboard supersedes an older,
        // unconsumed backup of that key. Leave unrelated saved words alone.
        if try tableExists(table + "_user", in: db) {
            try db.execute(sql: """
                DELETE FROM \(backup) WHERE (code, word) IN (
                    SELECT code, word FROM cold_snapshot.im_removal_edit
                    WHERE tbl = ? AND removal_rev > ? AND removal_rev <= ? AND edit_rev > 0
                )
                """, arguments: arguments)
        }
        if keepHot { try addUserRecordsToBackup(table, in: db) }
        let edits = """
            FROM cold_snapshot.im_removal_edit
            WHERE tbl = ? AND edit_rev > ? AND removal_rev <= ?
            """
        // A new table may have been installed and removed before the keyboard first saw it.
        if try !tableExists(table + "_user", in: db) {
            try db.execute(sql: """
                CREATE TABLE \(backup) AS SELECT * FROM cold_snapshot.\(quotedIdentifier(table)) WHERE 0
                """)
        }
        try db.execute(sql: """
            DELETE FROM \(backup) WHERE (code, word) IN (SELECT code, word \(edits))
            """, arguments: arguments)
        try db.execute(sql: """
            INSERT INTO \(backup) (code, word, score)
            SELECT code, word, score \(edits) AND score > 0
            """, arguments: arguments)
        try fillBackupFromAppRows(table, schema: "cold_snapshot.", after: hotRevision,
                                  through: removal, in: db)
    }

    /// Scores that only the app had, saved without a fence (edit_rev 0). A value that the backup
    /// already has wins, and so does a later edit or delete in the editor.
    private static func fillBackupFromAppRows(_ table: String, schema: String, after: Int,
                                              through: Int, in db: Database) throws {
        let backup = quotedIdentifier(table + "_user")
        try db.execute(sql: """
            INSERT INTO \(backup) (code, word, score)
            SELECT e.code, e.word, e.score FROM \(schema)im_removal_edit e
            WHERE e.tbl = ? AND e.removal_rev > ? AND e.removal_rev <= ?
              AND e.edit_rev = 0 AND e.score > 0
              AND NOT EXISTS (
                  SELECT 1 FROM \(schema)editor_fence f WHERE f.tbl = e.tbl AND f.k1 = e.code
                  AND f.k2 = e.word AND f.revision > e.removal_rev
              )
              AND (e.code, e.word) NOT IN (SELECT code, word FROM \(backup)
                                           WHERE code IS NOT NULL AND word IS NOT NULL)
            """, arguments: [table, after, through])
    }

    // A first launch or a rebuild takes the app's whole file, including its revision.
    // Finish pending removals on the private temporary copy before making it current.
    static func prepareCopiedRemovalEdits(at url: URL) throws {
        let connection = try SyncDatabaseConnection(databaseURL: url)
        try connection.write { db in
            guard try tableExists("im_removal_edit", in: db) else { return }
            for table in try String.fetchAll(db, sql: "SELECT DISTINCT tbl FROM im_removal_edit") {
                guard isSafeTableName(table), try tableExists(table, in: db),
                      let last = try Row.fetchOne(db, sql: """
                          SELECT revision, action, preserve_learning FROM im_lifecycle_intent
                          WHERE tbl = ? ORDER BY revision DESC LIMIT 1
                          """, arguments: [table]) else { continue }
                let revision: Int = last["revision"]
                try upsertMeta("removed:\(table)", value: String(revision), in: db)
                let backup = quotedIdentifier(table + "_user")
                try db.execute(sql: """
                    CREATE TABLE IF NOT EXISTS \(backup) AS SELECT * FROM \(quotedIdentifier(table)) WHERE 0
                    """)
                try db.execute(sql: """
                    DELETE FROM \(backup) WHERE (code, word) IN
                        (SELECT code, word FROM im_removal_edit WHERE tbl = ? AND edit_rev > 0)
                    """, arguments: [table])
                // A later manual edit (including a deletion) wins over a saved value.
                try db.execute(sql: """
                    INSERT INTO \(backup) (code, word, score)
                    SELECT e.code, e.word, e.score FROM im_removal_edit e
                    WHERE e.tbl = ? AND e.edit_rev > 0 AND e.score > 0 AND NOT EXISTS (
                        SELECT 1 FROM editor_fence f WHERE f.tbl = e.tbl AND f.k1 = e.code
                        AND f.k2 = e.word AND f.revision > e.removal_rev
                    )
                    """, arguments: [table])
                try fillBackupFromAppRows(table, schema: "", after: 0, through: revision, in: db)
                if last["action"] as String == "install", last["preserve_learning"] as Int == 1 {
                    try restoreUserRecords(table, observedRevision: revision, in: db)
                }
            }
            try db.execute(sql: "DELETE FROM im_removal_edit")
        }
    }

    private static func restoreUserRecords(_ table: String,
                                           observedRevision: Int,
                                           in db: Database) throws {
        let backup = table + "_user"
        guard try tableExists(backup, in: db) else { return }
        let records = try Row.fetchAll(db, sql: """
            SELECT code, word, score FROM \(quotedIdentifier(backup))
            WHERE code IS NOT NULL AND code <> ''
              AND word IS NOT NULL AND word <> ''
            ORDER BY rowid
            """)
        for row in records {
            guard let code = row["code"] as String?,
                  let word = row["word"] as String?,
                  !code.isEmpty,
                  !word.isEmpty else { continue }
            let score = row["score"] as Int? ?? 0
            try updateOrInsertMapping(table: table,
                                      code: code,
                                      word: word,
                                      score: score,
                                      in: db)
            try upsertOutbox(table: table,
                             k1: code,
                             k2: word,
                             observedRevision: observedRevision,
                             in: db)
        }
        try db.execute(sql: "DROP TABLE IF EXISTS \(quotedIdentifier(backup))")
    }

    private static func updateOrInsertMapping(table: String,
                                              code: String,
                                              word: String,
                                              score: Int,
                                              in db: Database) throws {
        try db.execute(sql: """
            UPDATE \(quotedIdentifier(table))
            SET score = ?
            WHERE code = ? AND word = ? AND word IS NOT NULL
            """, arguments: [score, code, word])
        guard db.changesCount == 0 else { return }

        let columns = try Self.columns(in: table, schema: nil, db: db)
        if columns.contains("code3r") {
            try db.execute(sql: """
                INSERT INTO \(quotedIdentifier(table)) (code, word, score, basescore, code3r)
                VALUES (?, ?, ?, 0, ?)
                """, arguments: [code, word, score, table == "phonetic" ? LimeDB.tonelessCode(code) : nil])
        } else {
            try db.execute(sql: """
                INSERT INTO \(quotedIdentifier(table)) (code, word, score, basescore)
                VALUES (?, ?, ?, 0)
                """, arguments: [code, word, score])
        }
    }

    private static func ensureLearnOutbox(in db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS learn_outbox (
                tbl          TEXT    NOT NULL,
                k1           TEXT    NOT NULL,
                k2           TEXT    NOT NULL,
                observed_rev INTEGER NOT NULL,
                version      INTEGER NOT NULL,
                PRIMARY KEY (tbl, k1, k2)
            ) WITHOUT ROWID
            """)
    }

    private static func upsertOutbox(table: String,
                                     k1: String,
                                     k2: String,
                                     observedRevision: Int,
                                     in db: Database) throws {
        try ensureLearnOutbox(in: db)
        try db.execute(sql: """
            INSERT INTO learn_outbox(tbl, k1, k2, observed_rev, version)
            VALUES (?, ?, ?, ?, 1)
            ON CONFLICT(tbl, k1, k2) DO UPDATE SET
                observed_rev = excluded.observed_rev,
                version = learn_outbox.version + 1
            """, arguments: [table, k1, k2, observedRevision])
    }

    private static func seedLegacyLearningDiff(table: String,
                                               observedRevision: Int,
                                               in db: Database) throws {
        guard try tableExists(table, in: db) else { return }
        try ensureLearnOutbox(in: db)
        let key = keyColumns(for: table)
        let hotTable = quotedIdentifier(table)
        let coldTable = "cold_snapshot.\(quotedIdentifier(table))"
        let hotK1 = "hot.\(quotedIdentifier(key.k1))"
        let hotK2 = "hot.\(quotedIdentifier(key.k2))"
        let coldK1 = "cold.\(quotedIdentifier(key.k1))"
        let coldK2 = "cold.\(quotedIdentifier(key.k2))"
        let hotScore = "IFNULL(hot.\(quotedIdentifier("score")), 0)"
        let coldScore = "IFNULL(cold.\(quotedIdentifier("score")), 0)"
        let rows: [Row]
        if try tableExists(table, schema: "cold_snapshot", in: db) {
            rows = try Row.fetchAll(db, sql: """
                SELECT \(hotK1) AS k1, \(hotK2) AS k2
                FROM \(hotTable) hot
                LEFT JOIN \(coldTable) cold
                  ON \(coldK1) = \(hotK1)
                 AND \(coldK2) = \(hotK2)
                 AND \(coldK2) IS NOT NULL
                WHERE \(hotK1) IS NOT NULL AND \(hotK1) <> ''
                  AND \(hotK2) IS NOT NULL AND \(hotK2) <> ''
                  AND (cold.rowid IS NULL OR \(coldScore) <> \(hotScore))
                GROUP BY \(hotK1), \(hotK2)
                """)
        } else {
            rows = try Row.fetchAll(db, sql: """
                SELECT \(quotedIdentifier(key.k1)) AS k1, \(quotedIdentifier(key.k2)) AS k2
                FROM \(hotTable)
                WHERE \(quotedIdentifier(key.k1)) IS NOT NULL AND \(quotedIdentifier(key.k1)) <> ''
                  AND \(quotedIdentifier(key.k2)) IS NOT NULL AND \(quotedIdentifier(key.k2)) <> ''
                GROUP BY \(quotedIdentifier(key.k1)), \(quotedIdentifier(key.k2))
                """)
        }
        for row in rows {
            guard let k1 = row["k1"] as String?,
                  let k2 = row["k2"] as String?,
                  !k1.isEmpty,
                  !k2.isEmpty else { continue }
            try seedOutbox(table: table, k1: k1, k2: k2,
                           observedRevision: observedRevision, in: db)
        }
    }

    private static func seedOutbox(table: String,
                                   k1: String,
                                   k2: String,
                                   observedRevision: Int,
                                   in db: Database) throws {
        try db.execute(sql: """
            INSERT INTO learn_outbox(tbl, k1, k2, observed_rev, version)
            VALUES (?, ?, ?, ?, 1)
            ON CONFLICT(tbl, k1, k2) DO UPDATE SET
                observed_rev = excluded.observed_rev
            """, arguments: [table, k1, k2, observedRevision])
    }

    @discardableResult
    func flushPendingLearning(hasFullAccess: Bool = true) throws -> Bool {
        guard hasFullAccess else { return false }
        return try dbServer.alone { try flushPendingLearningAlone() }
    }

    private func flushPendingLearningAlone() throws -> Bool {
        let liveColdURL = appGroupBaseURL.appendingPathComponent(SyncDatabaseLocator.databaseName)
        guard FileManager.default.fileExists(atPath: liveColdURL.path) else { return false }

        let lock = try KeyboardFlushLock.shared(baseURL: appGroupBaseURL)
        guard try lock.lock(timeout: 0) else { return false }
        defer {
            do {
                try lock.unlock()
            } catch {
            }
        }

        // A5/A6 pre-capture sweep (§4.4): entries that can never be captured — unsafe or
        // missing table, or a logical key with no surviving hot row (the pre-fix unmarked
        // drop/copy paths left both kinds behind on real devices) — are undeliverable by
        // definition and only inflate the relay-reported pend. One hot write transaction
        // under the flush lock, so it cannot race a learning write (row + entry commit
        // together).
        let orphanSweepConnection = try SyncDatabaseConnection(databaseURL: hotDatabaseURL)
        try orphanSweepConnection.write { db in
            guard try Self.tableExists("learn_outbox", in: db) else { return }
            for table in try String.fetchAll(db, sql: "SELECT DISTINCT tbl FROM learn_outbox") {
                try Self.deleteUncapturableOutbox(table: table, in: db)
            }
        }

        let snapshot = try capturePendingLearning()
        guard !snapshot.items.isEmpty || !snapshot.removals.isEmpty else { return false }
        try beforeColdFlushWriteForTest?()

        var acknowledged: [LearningItem] = []
        do {
            let coldConnection = try SyncDatabaseConnection(databaseURL: liveColdURL)
            try coldConnection.write { db in
                let marker = try String.fetchOne(db,
                                                 sql: "SELECT value FROM sync_meta WHERE key = 'editor_fence_protocol'") == "1"
                let coldEpoch = try String.fetchOne(db,
                                                    sql: "SELECT value FROM sync_meta WHERE key = ?",
                                                    arguments: [SyncMetaStore.epochUUIDKey])
                // Mirror scanAndApply's convergence rule exactly (§4.3): applied_epoch
                // records the applied cold epoch and is deliberately ABSENT for an
                // install-only (nil-epoch) cold — nil == nil is a match, NOT a mismatch.
                // hot.epoch_uuid covers a completed restore copy whose applied_epoch stamp
                // was interrupted (the whole-file swap self-marks hot with cold's epoch).
                // The old `appliedEpoch ?? hotEpoch` collapse compared cold(nil) against
                // hot's random bootstrap UUID and rejected every install-only flush forever.
                let epochApplied = coldEpoch == snapshot.appliedEpoch
                    || coldEpoch == snapshot.hotEpoch
                guard marker, epochApplied else {
                    throw FlushAbort.markerOrEpochRejected
                }

                for item in snapshot.items {
                    if try Self.hasNewerFence(than: item.observedRevision, for: item, in: db) {
                        acknowledged.append(item)
                        continue
                    }
                    guard try Self.applyLearning(item, in: db) else { continue }
                    acknowledged.append(item)
                }
                // A learning write from a later revision confirms that the keyboard
                // has already processed the removal. Retire only those saved edits.
                if try Self.tableExists("im_removal_edit", in: db) {
                    for (table, revision) in snapshot.removals {
                        try db.execute(sql: """
                            DELETE FROM im_removal_edit WHERE tbl = ? AND removal_rev <= ?
                            AND IFNULL(score, 0) <= 0
                            """, arguments: [table, revision])
                    }
                    var received: [String: Int] = [:]
                    for item in acknowledged {
                        received[item.table] = max(received[item.table] ?? 0, item.observedRevision)
                    }
                    for (table, revision) in received {
                        try db.execute(sql: "DELETE FROM im_removal_edit WHERE tbl = ? AND removal_rev <= ?",
                                       arguments: [table, revision])
                    }
                }
            }
        } catch FlushAbort.markerOrEpochRejected {
            NSLog("TableSyncEngine: learning flush rejected by protocol marker or epoch")
            return false
        }

        if !snapshot.removals.isEmpty {
            try orphanSweepConnection.write { db in
                for (table, revision) in snapshot.removals {
                    try db.execute(sql: "DELETE FROM sync_meta WHERE key = ? AND value = ?",
                                   arguments: ["removed:\(table)", String(revision)])
                }
            }
        }
        try afterColdFlushCommitForTest?()
        guard !acknowledged.isEmpty else { return false }
        try acknowledge(acknowledged)
        return true
    }

    /// Amendment A2: undelivered learning rows, reported to the app in the relay answer
    /// (`pend=`) so editing unlocks only on a proven-drained outbox.
    func pendingLearningCount() throws -> Int {
        let connection = try SyncDatabaseConnection(databaseURL: hotDatabaseURL)
        return try connection.read { db in
            guard try Self.tableExists("learn_outbox", in: db) else { return 0 }
            return try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM learn_outbox") ?? 0
        }
    }

    private func capturePendingLearning() throws -> (appliedEpoch: String?, hotEpoch: String?, items: [LearningItem], removals: [String: Int]) {
        let connection = try SyncDatabaseConnection(databaseURL: hotDatabaseURL)
        return try connection.read { db in
            // Both values are captured RAW — the flush's cold-transaction guard applies
            // scanAndApply's two-term convergence rule. Collapsing them here with
            // `appliedEpoch ?? hotEpoch` loses the install-only nil-lineage case (A4).
            let appliedEpoch = try String.fetchOne(db,
                                                   sql: "SELECT value FROM sync_meta WHERE key = ?",
                                                   arguments: [SyncMetaStore.appliedEpochKey])
            let hotEpoch = try String.fetchOne(db,
                                               sql: "SELECT value FROM sync_meta WHERE key = ?",
                                               arguments: [SyncMetaStore.epochUUIDKey])
            var removals: [String: Int] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT key, value FROM sync_meta WHERE key GLOB 'removed:*'") {
                let key: String = row["key"]
                removals[String(key.dropFirst("removed:".count))] = Int(row["value"] as String)
            }
            guard try Self.tableExists("learn_outbox", in: db) else {
                return (appliedEpoch, hotEpoch, [], removals)
            }
            let outbox = try Row.fetchAll(db, sql: """
                SELECT tbl, k1, k2, observed_rev, version
                FROM learn_outbox
                ORDER BY tbl, k1, k2
                """)
            var items: [LearningItem] = []
            for row in outbox {
                guard let table = row["tbl"] as String?,
                      Self.isSafeTableName(table),
                      let k1 = row["k1"] as String?,
                      let k2 = row["k2"] as String?,
                      let observedRevision = row["observed_rev"] as Int?,
                      let version = row["version"] as Int?,
                      try Self.tableExists(table, in: db)
                else { continue }

                let key = Self.keyColumns(for: table)
                let columns = try Self.columns(in: table, schema: nil, db: db)
                let baseScoreSQL = columns.contains("basescore") ? "basescore" : "NULL"
                let code3rSQL = columns.contains("code3r") ? "code3r" : "NULL"
                guard let hotRow = try Row.fetchOne(db, sql: """
                    SELECT score, \(baseScoreSQL) AS basescore, \(code3rSQL) AS code3r
                    FROM \(Self.quotedIdentifier(table))
                    WHERE \(Self.quotedIdentifier(key.k1)) = ?
                      AND \(Self.quotedIdentifier(key.k2)) = ?
                      AND \(Self.quotedIdentifier(key.k2)) IS NOT NULL
                    LIMIT 1
                    """, arguments: [k1, k2]) else { continue }
                items.append(LearningItem(table: table,
                                          k1: k1,
                                          k2: k2,
                                          observedRevision: observedRevision,
                                          version: version,
                                          score: hotRow["score"] as Int? ?? 0,
                                          baseScore: hotRow["basescore"] as Int?,
                                          code3r: hotRow["code3r"] as String?,
                                          isRelated: table == "related"))
            }
            return (appliedEpoch, hotEpoch, items, removals)
        }
    }

    private func acknowledge(_ items: [LearningItem]) throws {
        let connection = try SyncDatabaseConnection(databaseURL: hotDatabaseURL)
        try connection.write { db in
            guard try Self.tableExists("learn_outbox", in: db) else { return }
            for item in items {
                try db.execute(sql: """
                    DELETE FROM learn_outbox
                    WHERE tbl = ? AND k1 = ? AND k2 = ? AND version = ?
                    """, arguments: [item.table, item.k1, item.k2, item.version])
            }
        }
    }

    private static func hasNewerFence(than observedRevision: Int,
                                      for item: LearningItem,
                                      in db: Database) throws -> Bool {
        if try tableExists("editor_table_fence", in: db),
           let tableFence = try Int.fetchOne(db, sql: """
                SELECT revision FROM editor_table_fence
                WHERE tbl = ? AND revision > ?
                """, arguments: [item.table, observedRevision]),
           tableFence > observedRevision {
            return true
        }
        guard try tableExists("editor_fence", in: db) else { return false }
        let rowFence = try Int.fetchOne(db, sql: """
            SELECT revision FROM editor_fence
            WHERE tbl = ? AND k1 = ? AND k2 = ? AND revision > ?
            """, arguments: [item.table, item.k1, item.k2, observedRevision])
        return rowFence != nil
    }

    private static func applyLearning(_ item: LearningItem, in db: Database) throws -> Bool {
        guard try tableExists(item.table, in: db) else { return false }
        if item.isRelated {
            try db.execute(sql: """
                UPDATE related
                SET score = ?
                WHERE pword = ? AND cword = ? AND cword IS NOT NULL
                """, arguments: [item.score, item.k1, item.k2])
            guard db.changesCount == 0 else { return true }
            try db.execute(sql: """
                INSERT INTO related (pword, cword, basescore, score)
                SELECT ?, ?, ?, ?
                WHERE NOT EXISTS (
                    SELECT 1 FROM related
                    WHERE pword = ? AND cword = ? AND cword IS NOT NULL
                )
                """, arguments: [item.k1, item.k2, item.baseScore ?? 0, item.score, item.k1, item.k2])
            return db.changesCount > 0
        }

        try db.execute(sql: """
            UPDATE \(quotedIdentifier(item.table))
            SET score = ?
            WHERE code = ? AND word = ? AND word IS NOT NULL
            """, arguments: [item.score, item.k1, item.k2])
        guard db.changesCount == 0 else { return true }

        let columns = try Self.columns(in: item.table, schema: nil, db: db)
        if columns.contains("code3r") {
            try db.execute(sql: """
                INSERT INTO \(quotedIdentifier(item.table)) (code, word, score, basescore, code3r)
                SELECT ?, ?, ?, ?, ?
                WHERE NOT EXISTS (
                    SELECT 1 FROM \(quotedIdentifier(item.table))
                    WHERE code = ? AND word = ? AND word IS NOT NULL
                )
                """, arguments: [
                    item.k1,
                    item.k2,
                    item.score,
                    item.baseScore ?? 0,
                    item.table == "phonetic" ? LimeDB.tonelessCode(item.k1) : item.code3r,
                    item.k1,
                    item.k2,
                ])
        } else {
            try db.execute(sql: """
                INSERT INTO \(quotedIdentifier(item.table)) (code, word, score, basescore)
                SELECT ?, ?, ?, ?
                WHERE NOT EXISTS (
                    SELECT 1 FROM \(quotedIdentifier(item.table))
                    WHERE code = ? AND word = ? AND word IS NOT NULL
                )
                """, arguments: [item.k1, item.k2, item.score, item.baseScore ?? 0, item.k1, item.k2])
        }
        return db.changesCount > 0
    }

    private func revisions(in databaseURL: URL) throws -> [String: Int] {
        _ = try SyncMetaStore(databaseURL: databaseURL)
        let connection = try SyncDatabaseConnection(databaseURL: databaseURL)
        return try connection.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT key, value FROM sync_meta WHERE key LIKE 'rev:%'
                """)
            var revisions: [String: Int] = [:]
            for row in rows {
                guard let key = row["key"] as String?,
                      let value = Int(row["value"] as String? ?? ""),
                      key.hasPrefix("rev:")
                else { continue }
                revisions[String(key.dropFirst(4))] = value
            }
            return revisions
        }
    }

    private static func copy(_ table: String, fromSchema schema: String, in db: Database) throws {
        let tableName = quotedIdentifier(table)
        if try !tableExists(table, in: db),
           let createSQL = try String.fetchOne(db, sql: """
                SELECT sql FROM \(quotedIdentifier(schema)).sqlite_master
                WHERE type='table' AND name=?
                """, arguments: [table]) {
            try db.execute(sql: createSQL)
        }

        let columns = try Row.fetchAll(db, sql: """
            PRAGMA \(quotedIdentifier(schema)).table_info(\(tableName))
            """).compactMap { $0["name"] as String? }
        guard !columns.isEmpty else { return }
        let columnList = columns.map(quotedIdentifier).joined(separator: ", ")

        try db.execute(sql: "DELETE FROM \(tableName)")
        try db.execute(sql: """
            INSERT OR REPLACE INTO \(tableName) (\(columnList))
            SELECT \(columnList) FROM \(quotedIdentifier(schema)).\(tableName)
            """)
        guard table == "related" else { return }
        // A backup comes from the keyboard, so this database must also say which supplied table it has.
        let hasVersion = try tableExists("supplied_version", schema: schema, in: db)
        let version = try hasVersion ? Int.fetchOne(db, sql: """
            SELECT version FROM \(quotedIdentifier(schema)).supplied_version WHERE name = 'related'
            """) : nil
        if let version {
            try LimeDB.setSuppliedRelatedVersion(version, db: db)
        } else if try tableExists("supplied_version", in: db) {
            try db.execute(sql: "DELETE FROM main.supplied_version WHERE name = 'related'")
        }
    }

    private static func drop(_ table: String, in db: Database) throws {
        try db.execute(sql: "DROP TABLE IF EXISTS \(quotedIdentifier(table))")
    }

    private static func tableExists(_ table: String, schema: String? = nil, in db: Database) throws -> Bool {
        let master = schema.map { "\(quotedIdentifier($0)).sqlite_master" } ?? "sqlite_master"
        return try (Int.fetchOne(db, sql: """
            SELECT COUNT(*) FROM \(master) WHERE type='table' AND name=?
            """, arguments: [table]) ?? 0) > 0
    }

    private static func columns(in table: String, schema: String?, db: Database) throws -> [String] {
        let tableName = quotedIdentifier(table)
        if let schema {
            return try Row.fetchAll(db, sql: """
                PRAGMA \(quotedIdentifier(schema)).table_info(\(tableName))
                """).compactMap { $0["name"] as String? }
        }
        return try Row.fetchAll(db, sql: "PRAGMA table_info(\(tableName))")
            .compactMap { $0["name"] as String? }
    }

    private static func upsertMeta(_ key: String, value: String, in db: Database) throws {
        try db.execute(sql: """
            INSERT INTO sync_meta(key, value) VALUES (?, ?)
            ON CONFLICT(key) DO UPDATE SET value = excluded.value
            """, arguments: [key, value])
    }

    private static func deleteMeta(_ key: String, in db: Database) throws {
        try db.execute(sql: "DELETE FROM sync_meta WHERE key = ?", arguments: [key])
    }

    private static func quotedIdentifier(_ identifier: String) -> String {
        "\"\(identifier.replacingOccurrences(of: "\"", with: "\"\""))\""
    }

    private static func renameReplacing(_ source: URL, with destination: URL) throws {
        guard rename(source.path, destination.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    private static func isSafeTableName(_ table: String) -> Bool {
        guard table != "sync_meta", !table.hasPrefix("sqlite_") else { return false }
        return table.range(of: #"^[A-Za-z][A-Za-z0-9_]*$"#,
                           options: .regularExpression) != nil
    }

}

private enum TableSyncEngineError: LocalizedError {
    case hotRebuildEpochChanged
    case coldSnapshotChanged
    case markedUnfencedRevisionGap(String)

    var errorDescription: String? {
        switch self {
        case .hotRebuildEpochChanged:
            return "Hot rebuild epoch changed before install"
        case .coldSnapshotChanged:
            return "Cold snapshot changed during synchronization; retry the scan"
        case .markedUnfencedRevisionGap(let table):
            return "Marked cold revision advanced without a fence for table: \(table)"
        }
    }
}

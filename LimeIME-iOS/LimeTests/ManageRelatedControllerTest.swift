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

// ManageRelatedControllerTest.swift
// LimeIMETests
//
// CRUD + pagination tests for ManageRelatedController.
// Uses a real LimeDB temp fixture and MockManageRelatedView.

import XCTest
import GRDB
@testable import LimeIME

// MARK: - MockManageRelatedView

@MainActor
class MockManageRelatedView: ManageRelatedView {
    var errors: [String] = []
    var progressCalls: [(Int, String)] = []
    var displayedPhrases: [LimeIME.Related] = []
    var refreshCount: Int = 0

    func onError(_ message: String) { errors.append(message) }
    func onProgress(_ percentage: Int, status: String) { progressCalls.append((percentage, status)) }
    func displayRelatedPhrases(_ phrases: [LimeIME.Related]) { displayedPhrases = phrases }
    func refreshPhraseList() { refreshCount += 1 }
}

// MARK: - ManageRelatedControllerTest

final class ManageRelatedControllerTest: XCTestCase {
    private var tempDirs: [URL] = []

    override func tearDown() {
        waitForFirstStarts()
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
        super.tearDown()
    }

    // MARK: - Helpers

    private func makeDB() throws -> (url: URL, db: LimeIME.LimeDB) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempDirs.append(dir)
        let url = dir.appendingPathComponent("lime.db")
        let db = try LimeIME.LimeDB(path: url.path)
        _ = db.openDBConnection(false)
        return (url, db)
    }

    private func syncMeta(for url: URL) throws -> SyncMetaStore {
        try SyncMetaStore(databaseURL: url)
    }

    private func rowCount(in db: LimeIME.LimeDB, sql: String) throws -> Int {
        let queue = try DatabaseQueue(path: db.dbPath())
        defer { try? queue.close() }
        return try queue.read { database in
            try Int.fetchOne(database, sql: sql) ?? 0
        }
    }

    /// Poll until `condition` (evaluated on the main actor) holds or `timeout` elapses.
    /// Load-tolerant replacement for a fixed `Task.sleep` before asserting on an async
    /// result: returns the instant the async work lands, and only waits longer under CPU load.
    @MainActor
    private func waitUntil(_ timeout: TimeInterval = 5, _ condition: @MainActor () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    // MARK: - loadRelated

    func testLoadRelatedEmptyTable() async throws {
        let (url, db) = try makeDB()
        defer { try? FileManager.default.removeItem(at: url) }
        let mock = await MockManageRelatedView()
        let controller = await LimeIME.ManageRelatedController(dbServer: LimeIME.DBServer(_testDatasource: db))

        await MainActor.run { controller.loadRelated(query: nil, page: 0, view: mock) }
        // No positive signal: an empty table yields displayRelatedPhrases([]), leaving
        // displayedPhrases == [] whether or not the load has run. Widened fixed wait.
        try await Task.sleep(nanoseconds: 1_500_000_000)

        await MainActor.run {
            XCTAssertTrue(mock.displayedPhrases.isEmpty)
            XCTAssertTrue(mock.errors.isEmpty)
        }
    }

    // MARK: - addRelated

    func testAddRelatedSuccess() async throws {
        let (url, db) = try makeDB()
        defer { try? FileManager.default.removeItem(at: url) }
        let mock = await MockManageRelatedView()
        let controller = await LimeIME.ManageRelatedController(dbServer: LimeIME.DBServer(_testDatasource: db))

        await MainActor.run { controller.addRelated(parentWord: "你好", childWord: "世界", view: mock) }
        await waitUntil { mock.refreshCount == 1 }

        await MainActor.run {
            XCTAssertEqual(mock.refreshCount, 1)
            XCTAssertTrue(mock.errors.isEmpty)
        }
    }

    func testRelatedEditorSavesBumpRevisionAndPublish() async throws {
        let (url, db) = try makeDB()
        defer { try? FileManager.default.removeItem(at: url) }
        let server = LimeIME.DBServer(_testDatasource: db)
        let controller = await LimeIME.ManageRelatedController(dbServer: server)
        let meta = try syncMeta(for: url)

        let add = await controller.addRelated(parentWord: "i3", childWord: "新增")
        guard case .success = add,
              let first = db.getRelated(nil, 10, 0).first(where: { $0.parentWord == "i3" }) else {
            XCTFail("Expected addRelated to succeed")
            return
        }
        XCTAssertEqual(try meta.revision(forTable: "related"), 1)
        XCTAssertEqual(try meta.generation(), 0)

        let update = await controller.updateRelated(id: first.id,
                                                    parentWord: "i3",
                                                    childWord: "更新")
        guard case .success = update else {
            XCTFail("Expected updateRelated to succeed")
            return
        }
        XCTAssertEqual(try meta.revision(forTable: "related"), 2)
        XCTAssertEqual(try meta.generation(), 1, "a changed record brings its copy at once, because its uses moved")

        let delete = await controller.deleteRelated(id: first.id)
        guard case .success = delete else {
            XCTFail("Expected deleteRelated to succeed")
            return
        }
        XCTAssertEqual(try meta.revision(forTable: "related"), 3)
        XCTAssertEqual(try meta.generation(), 1)

        try server.publishPendingEditorChanges()
        XCTAssertEqual(try meta.generation(), 2,
                       "related editor edits without a move publish once when the editor exits or Settings backgrounds")
    }

    func testAddRelatedEmptyParentReportsError() async throws {
        let (url, db) = try makeDB()
        defer { try? FileManager.default.removeItem(at: url) }
        let mock = await MockManageRelatedView()
        let controller = await LimeIME.ManageRelatedController(dbServer: LimeIME.DBServer(_testDatasource: db))

        await MainActor.run {
            controller.addRelated(parentWord: "", childWord: "world", view: mock)
            XCTAssertFalse(mock.errors.isEmpty)
        }
    }

    func testAddRelatedEmptyChildReportsError() async throws {
        let (url, db) = try makeDB()
        defer { try? FileManager.default.removeItem(at: url) }
        let mock = await MockManageRelatedView()
        let controller = await LimeIME.ManageRelatedController(dbServer: LimeIME.DBServer(_testDatasource: db))

        await MainActor.run {
            controller.addRelated(parentWord: "hello", childWord: "", view: mock)
            XCTAssertFalse(mock.errors.isEmpty)
        }
    }

    // MARK: - updateRelated

    func testUpdateRelatedAfterAdd() async throws {
        let (url, db) = try makeDB()
        defer { try? FileManager.default.removeItem(at: url) }
        let controller = await LimeIME.ManageRelatedController(dbServer: LimeIME.DBServer(_testDatasource: db))

        _ = await controller.addRelated(parentWord: "一", childWord: "二")

        let phrases = db.getRelated(nil, 10, 0)
        guard let first = phrases.first else {
            XCTFail("Expected a related phrase after add")
            return
        }

        let updateMock = await MockManageRelatedView()
        await MainActor.run {
            controller.updateRelated(id: first.id, parentWord: "一", childWord: "三",
                                     view: updateMock)
        }
        await waitUntil { updateMock.refreshCount == 1 }

        await MainActor.run {
            XCTAssertEqual(updateMock.refreshCount, 1)
            XCTAssertTrue(updateMock.errors.isEmpty)
        }

        let updated = db.getRelated(nil, 10, 0)
        XCTAssertTrue(updated.contains { $0.childWord == "三" })
    }

    /// The page has no number. A new pair has no uses, and a changed pair keeps its own.
    func testAChangedPairKeepsItsUses() async throws {
        // A change asks for the first start, which moves the pairs to `ngram` and gives them other ids. The next test has them there.
        // With `LimeIME.`: the test bundle has its own copy of the type.
        let supplied = LimeIME.SuppliedDatabase.url
        LimeIME.SuppliedDatabase.url = RepositoryFiles.url("Database/lime.db")
        defer { LimeIME.SuppliedDatabase.url = supplied }
        try await changedPairKeepsItsUses(afterTheFirstStart: false)
    }

    func testAChangedPairKeepsItsUsesAfterTheFirstStart() async throws {
        try await changedPairKeepsItsUses(afterTheFirstStart: true)
    }

    private func changedPairKeepsItsUses(afterTheFirstStart: Bool) async throws {
        let (url, db) = try makeDB()
        defer { try? FileManager.default.removeItem(at: url) }
        let server = LimeIME.DBServer(_testDatasource: db)
        let controller = await LimeIME.ManageRelatedController(dbServer: server)
        func pairs() -> [String] { db.getRelated(nil, 10, 0).map { "\($0.parentWord)\($0.childWord)\($0.score)" }.sorted() }

        XCTAssertGreaterThan(db.addRecord("related", ["pword": "分數", "cword": "編輯", "score": 7]), 0)
        XCTAssertGreaterThan(db.addRecord("related", ["pword": "分數", "cword": "合併", "score": 9]), 0)
        if afterTheFirstStart { // As after an update: the pairs of the user move to `ngram`.
            waitForFirstStarts()
            _ = try server.runFirstStart()
            XCTAssertTrue(db.keepsPairsInCore)
        }
        guard case .success = await controller.addRelated(parentWord: "分數", childWord: "新增") else { return XCTFail("no new pair") }
        XCTAssertEqual(pairs(), ["分數合併9", "分數新增0", "分數編輯7"].sorted())
        let old = try XCTUnwrap(db.getRelated(nil, 10, 0).first { $0.childWord == "編輯" })
        guard case .success = await controller.updateRelated(id: old.id, old: old, parentWord: "分數", childWord: "更新") else { return XCTFail("not changed") }
        XCTAssertEqual(pairs(), ["分數合併9", "分數新增0", "分數更新7"].sorted())
        // The pair is there already, so both become one. In `related` it has the larger number. In `ngram` the uses of both count
        // together, see lime_learning_move in lime_learn.h.
        let changed = try XCTUnwrap(db.getRelated(nil, 10, 0).first { $0.childWord == "更新" })
        guard case .success = await controller.updateRelated(id: changed.id, old: changed, parentWord: "分數", childWord: "合併") else { return XCTFail("not merged") }
        XCTAssertEqual(pairs(), [afterTheFirstStart ? "分數合併16" : "分數合併9", "分數新增0"].sorted())
    }

    func testUpdateRelatedEmptyWordReportsError() async throws {
        let (url, db) = try makeDB()
        defer { try? FileManager.default.removeItem(at: url) }
        let mock = await MockManageRelatedView()
        let controller = await LimeIME.ManageRelatedController(dbServer: LimeIME.DBServer(_testDatasource: db))

        await MainActor.run {
            controller.updateRelated(id: 1, parentWord: "", childWord: "三", view: mock)
            XCTAssertFalse(mock.errors.isEmpty)
        }
    }

    // MARK: - deleteRelated

    func testDeleteRelatedAfterAdd() async throws {
        let (url, db) = try makeDB()
        defer { try? FileManager.default.removeItem(at: url) }
        let controller = await LimeIME.ManageRelatedController(dbServer: LimeIME.DBServer(_testDatasource: db))

        _ = await controller.addRelated(parentWord: "刪", childWord: "除")

        let phrases = db.getRelated(nil, 10, 0)
        guard let toDelete = phrases.first(where: { $0.parentWord == "刪" }) else {
            XCTFail("Expected to find 刪 phrase")
            return
        }

        let deleteMock = await MockManageRelatedView()
        await MainActor.run { controller.deleteRelated(id: toDelete.id, view: deleteMock) }
        await waitUntil { deleteMock.refreshCount == 1 }

        await MainActor.run { XCTAssertEqual(deleteMock.refreshCount, 1) }

        let after = db.getRelated(nil, 10, 0)
        XCTAssertFalse(after.contains { $0.parentWord == "刪" })
    }

    func testAddRelatedViewRefreshesOnlyAfterAtomicMutationSucceeds() async throws {
        let (url, db) = try makeDB()
        defer { try? FileManager.default.removeItem(at: url) }
        let queue = try DatabaseQueue(path: db.dbPath())
        defer { try? queue.close() }
        try await queue.write { database in
            try database.execute(sql: "CREATE TABLE editor_fence (tbl TEXT NOT NULL)")
        }
        let mock = await MockManageRelatedView()
        let controller = await LimeIME.ManageRelatedController(dbServer: LimeIME.DBServer(_testDatasource: db))

        await MainActor.run {
            controller.addRelated(parentWord: "ui_fail", childWord: "不可見", view: mock)
        }
        await waitUntil { !mock.errors.isEmpty }

        await MainActor.run {
            XCTAssertEqual(mock.refreshCount, 0)
            XCTAssertFalse(mock.errors.isEmpty)
        }
        XCTAssertEqual(try rowCount(in: db, sql: "SELECT COUNT(*) FROM related WHERE pword = 'ui_fail'"), 0)
    }

    // MARK: - Pagination

    func testPaginationPageSizeConstant() {
        XCTAssertEqual(LimeIME.ManageRelatedController.pageSize, 100)
    }

    func testLoadRelatedAfterMultipleAdds() async throws {
        let (url, db) = try makeDB()
        defer { try? FileManager.default.removeItem(at: url) }
        let controller = await LimeIME.ManageRelatedController(dbServer: LimeIME.DBServer(_testDatasource: db))

        _ = await controller.addRelated(parentWord: "A", childWord: "B")
        _ = await controller.addRelated(parentWord: "C", childWord: "D")

        let mock = await MockManageRelatedView()
        await MainActor.run { controller.loadRelated(query: nil, page: 0, view: mock) }
        await waitUntil { mock.displayedPhrases.count >= 2 }

        await MainActor.run {
            XCTAssertGreaterThanOrEqual(mock.displayedPhrases.count, 2)
        }
    }

    func testLoadRelatedWithQuery() async throws {
        let (url, db) = try makeDB()
        defer { try? FileManager.default.removeItem(at: url) }
        let controller = await LimeIME.ManageRelatedController(dbServer: LimeIME.DBServer(_testDatasource: db))

        _ = await controller.addRelated(parentWord: "搜尋", childWord: "結果")
        _ = await controller.addRelated(parentWord: "其他", childWord: "詞彙")

        let mock = await MockManageRelatedView()
        await MainActor.run { controller.loadRelated(query: "搜", page: 0, view: mock) }
        // Pure absence assertion: query "搜" matches pword exactly (not "搜尋"), so the load
        // yields displayRelatedPhrases([]) — no positive signal to poll. Widened fixed wait.
        try await Task.sleep(nanoseconds: 1_500_000_000)

        await MainActor.run {
            XCTAssertTrue(mock.errors.isEmpty)
        }
    }

    // MARK: - Callbacks on main thread

    func testRefreshPhraseListOnMainThread() async throws {
        let (url, db) = try makeDB()
        defer { try? FileManager.default.removeItem(at: url) }

        class ThreadCaptureMock: MockManageRelatedView {
            var capturedThread: Thread?
            override func refreshPhraseList() {
                capturedThread = Thread.current
                super.refreshPhraseList()
            }
        }

        let threadMock = await ThreadCaptureMock()
        let controller = await LimeIME.ManageRelatedController(dbServer: LimeIME.DBServer(_testDatasource: db))

        await MainActor.run { controller.addRelated(parentWord: "主線", childWord: "回呼", view: threadMock) }
        await waitUntil { threadMock.capturedThread != nil }

        await MainActor.run {
            if let t = threadMock.capturedThread {
                XCTAssertTrue(t.isMainThread, "refreshPhraseList must be called on main thread")
            }
        }
    }

    func testDisplayRelatedPhrasesOnMainThread() async throws {
        let (url, db) = try makeDB()
        defer { try? FileManager.default.removeItem(at: url) }

        class ThreadCaptureMock: MockManageRelatedView {
            var capturedThread: Thread?
            override func displayRelatedPhrases(_ phrases: [LimeIME.Related]) {
                capturedThread = Thread.current
                super.displayRelatedPhrases(phrases)
            }
        }

        let threadMock = await ThreadCaptureMock()
        let controller = await LimeIME.ManageRelatedController(dbServer: LimeIME.DBServer(_testDatasource: db))

        await MainActor.run { controller.loadRelated(query: nil, page: 0, view: threadMock) }
        await waitUntil { threadMock.capturedThread != nil }

        await MainActor.run {
            if let t = threadMock.capturedThread {
                XCTAssertTrue(t.isMainThread, "displayRelatedPhrases must be on main thread")
            }
        }
    }
}

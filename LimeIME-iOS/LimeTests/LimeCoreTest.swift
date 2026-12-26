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

import GRDB
import LimeCoreC
import XCTest
import ZIPFoundation
@testable import LimeIME

/// lime-core runs inside LIME. The app uses it only behind switches that are off. LimeCoreTest.java has the same tests for Android.
final class LimeCoreTest: XCTestCase {
    private var folder: URL!
    private var lime: URL { folder.appendingPathComponent("lime.db") }

    private let shipped = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Database/lime.db")

    /// A database of a user, made with the shipped file.
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("lime-core-𠮷-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("temp"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: shipped, to: lime)
        let queue = try DatabaseQueue(path: lime.path)
        try queue.writeWithoutTransaction { db in
            XCTAssertEqual(try String.fetchOne(db, sql: "PRAGMA journal_mode=WAL"), "wal")
            for (code, word, score) in [("su3", "你", 4), ("su3cl3", "你好", 3), ("ru4u;", "𠮷野家", 2)] {
                try db.execute(sql: "INSERT INTO phonetic(code,word,score,basescore) VALUES(?,?,?,0)", arguments: [code, word, score])
            }
            try db.execute(sql: "INSERT INTO related(pword,cword,score,basescore) VALUES('你好','世界',5,0)")
        }
        try queue.close()
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    func testConversionTakesTheLearningAndLeavesTheTables() throws {
        let queries = ["SELECT code,word,score FROM phonetic ORDER BY _id", "SELECT count(*),total(score),total(basescore) FROM related"]
        let before = try queries.map { try rows(lime, $0) }
        var places = 0
        var result = LimeCore.updateLearning(database: lime) { _, _, _ in places += 1; return true }
        XCTAssertEqual(result.code, LIME_OK, "\(result)")
        XCTAssertEqual(result.lines.map(\.status), [LIME_STATUS_DONE], "\(result)")
        XCTAssertGreaterThan(places, 0)
        let learned = "SELECT context,word,userscore FROM ngram ORDER BY context,userscore DESC"
        XCTAssertEqual(try rows(lime, learned), ["|你好|3", "|𠮷野家|2", "@#phonetic/ru4u;|𠮷野家|2", "@#phonetic/su3|你|4", "@#phonetic/su3cl3|你好|3", "你好|世界|5"])
        XCTAssertEqual(try queries.map { try rows(lime, $0) }, before)
        XCTAssertEqual(try rows(lime, "PRAGMA integrity_check"), ["ok"])
        XCTAssertEqual(try rows(lime, "PRAGMA journal_mode"), ["wal"], "the mode of the live file stays")

        result = LimeCore.updateLearning(database: lime)
        XCTAssertEqual(result.code, LIME_OK, "\(result)")
        XCTAssertEqual(try rows(lime, learned).count, 6)
    }

    /// The model comes into a file of LIME 6, and what the user learned stays. The backup has only the rows of the user.
    func testTheModelAndTheBackup() throws {
        let supplied = folder.appendingPathComponent("supplied.db")
        try makeSuppliedDatabase(supplied, words: [("", "你", -2.2), ("", "你好", -3.7)])
        try LimeCore.updateLearning(database: lime).orThrow()
        for _ in 0..<2 { try LimeCore.renewModel(database: lime, supplied: supplied).orThrow() }
        let ngram = "SELECT context,word,basescore IS NOT NULL,userscore FROM ngram ORDER BY context,word"
        XCTAssertEqual(try rows(lime, ngram), ["|你|1|0", "|你好|1|3", "|𠮷野家|0|2", "@#phonetic/ru4u;|𠮷野家|0|2", "@#phonetic/su3|你|0|4", "@#phonetic/su3cl3|你好|0|3", "你好|世界|0|5"])

        let backup = folder.appendingPathComponent("backup.zip")
        var result = LimeCore.writePackage(database: lime, settings: nil, output: backup)
        XCTAssertEqual(result.code, LIME_OK, "\(result)")
        XCTAssertEqual(result.lines.map(\.name), ["databases/lime.db"])
        // The ZIP code of LIME reads it.
        let unpacked = folder.appendingPathComponent("unpacked")
        try FileManager.default.unzipItem(at: backup, to: unpacked)
        let copy = unpacked.appendingPathComponent("databases/lime.db")
        XCTAssertEqual(try rows(copy, "SELECT word FROM phonetic WHERE score=2"), ["𠮷野家"])
        XCTAssertEqual(try rows(copy, ngram), ["|你好|0|3", "|𠮷野家|0|2", "@#phonetic/ru4u;|𠮷野家|0|2", "@#phonetic/su3|你|0|4", "@#phonetic/su3cl3|你好|0|3", "你好|世界|0|5"])

        // The package of another device of the user. The larger count is right, so the own package changes nothing.
        let temp = folder.appendingPathComponent("temp")
        result = LimeCore.merge(database: copy, backup: backup, folder: temp)
        XCTAssertEqual(result.code, LIME_OK, "\(result)")
        XCTAssertEqual(try rows(copy, ngram), ["|你好|0|3", "|𠮷野家|0|2", "@#phonetic/ru4u;|𠮷野家|0|2", "@#phonetic/su3|你|0|4", "@#phonetic/su3cl3|你好|0|3", "你好|世界|0|5"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: temp.path), [])
    }

    func testErrorsComeBackAsNumbers() {
        var result = LimeCore.updateLearning(database: folder.appendingPathComponent("missing.db"))
        XCTAssertEqual(result.code, LIME_SQLITE, "\(result)")
        XCTAssertEqual(result.sqlite & 255, 14, "SQLITE_CANTOPEN")
        XCTAssertThrowsError(try result.orThrow()) { XCTAssertTrue($0 is LimeCore.Failure) }

        result = LimeCore.updateLearning(database: lime) { _, _, _ in false }
        XCTAssertEqual(result.code, LIME_CANCELLED, "\(result)")
    }

    /// 𠮷 is above U+FFFF. The path takes it to lime-core, and the report brings it back.
    func testTextAboveFFFFGoesInBothDirections() throws {
        let backup = folder.appendingPathComponent("𠮷.zip")
        do {
            let archive = try Archive(url: backup, accessMode: .create)
            // A colon is not permitted, so lime-core refuses the package and reports this name.
            try archive.addEntry(with: "𠮷:", fileURL: lime)
        }
        let result = LimeCore.merge(database: lime, backup: backup, folder: folder.appendingPathComponent("temp"))
        XCTAssertEqual(result.code, LIME_UNSAFE, "\(result)")
        XCTAssertEqual(result.lines.map(\.detail), ["𠮷:"], "\(result)")
    }

    /// Each row as one text. The connection closes, so that lime-core can open the file.
    private func rows(_ file: URL, _ query: String) throws -> [String] {
        let queue = try DatabaseQueue(path: file.path)
        let rows = try queue.read { db in
            try Row.fetchAll(db, sql: query).map { row in
                row.databaseValues.map { value in String.fromDatabaseValue(value) ?? "\(value)" }.joined(separator: "|")
            }
        }
        try queue.close()
        return rows
    }
}

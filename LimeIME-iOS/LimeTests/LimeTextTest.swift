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
import XCTest
@testable import LimeIME

/// 繁簡 and the emoji of lime-core. LimeTextTest.java has the same tests for Android, with the same three files of expected results. See
/// LIME7.md.
///
/// It uses the copy of Shared in the test target, because the app has no emoji.bin.
final class LimeTextTest: XCTestCase {
    private let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    /// Most are the results of LIME 6. The file explains its fields.
    private let cases = "scripts/lime_text_cases.txt"
    /// The results of lime-core for the names of countries, where LIME 7 differs from LIME 6
    private let flagCases = "native/lime-core/txt/emoji_flag_cases.txt"
    /// The words and sentences of lime-core for 繁簡
    private let hanExamples = "native/lime-core/txt/han_words_examples.txt"
    private let groupSizes = [171, 388, 160, 131, 219, 85, 266, 224, 270]

    private var file: URL!
    private var datasource: LimeDB!

    override func setUpWithError() throws {
        file = FileManager.default.temporaryDirectory.appendingPathComponent("lime-text-\(UUID().uuidString).db")
        try FileManager.default.copyItem(at: repository.appendingPathComponent("Database/lime.db"), to: file)
        datasource = try LimeDB(path: file.path)
        // The results must not depend on this system.
        try XCTUnwrap(LimeEmoji.shared, "emoji.bin is not in the bundle").showOnly { _ in true }
    }

    override func tearDownWithError() throws {
        LimeEmoji.shared?.showOnly(LimeEmoji.canShow)
        try datasource?.closeForReplacement()
        datasource = nil
        for end in ["", "-wal", "-shm", "-journal"] { try? FileManager.default.removeItem(atPath: file.path + end) }
    }

    func testConversionGivesTheExpectedResults() throws {
        let rows = try rows(cases, "han")
        XCTAssertEqual(rows.count, 61)
        for fields in rows {
            XCTAssertEqual(LimeDB.hanConvert(fields[2], try XCTUnwrap(Int(fields[1]))), fields[3], "\(fields[1]) \(fields[2])")
        }
    }

    func testConversionKnowsTheWordsOfLimeCore() throws {
        var counts = [0, 0, 0], direction = 0
        for line in try lines(hanExamples) {
            if line.hasPrefix("[") { direction = line.hasPrefix("[繁") ? 1 : 2 }
            if direction == 0 || line.isEmpty || line.hasPrefix("#") || line.hasPrefix("[") { continue }
            for entry in line.components(separatedBy: " ") {
                // Without a > the text stays as it is.
                let example = entry.components(separatedBy: ">")
                XCTAssertEqual(LimeDB.hanConvert(example[0], direction), example[example.count - 1], example[0])
                counts[direction] += 1
            }
        }
        XCTAssertEqual(counts, [0, 149, 549])
    }

    /// Only for the log. The user waits for the conversion of each picked word.
    func testConversionWritesItsTimeIntoTheLog() {
        for text in ["干净的头发", String(repeating: "他随着音乐看着荧幕，", count: 100)] {
            var times = (0..<200).map { _ in
                let start = DispatchTime.now().uptimeNanoseconds
                let converted = LimeText.convert(text, 2)
                let time = DispatchTime.now().uptimeNanoseconds - start
                XCTAssertEqual(converted.count, text.count)
                return time / 1000
            }
            let first = times[0]
            times.sort()
            NSLog("LimeTextTest: 繁簡 of \(text.count) characters: first \(first), middle \(times[100]), slowest \(times[199]) microseconds")
        }
    }

    /// Each text that the conversion cannot change stays as it is. The user must never lose a text.
    func testConversionNeverLosesAText() {
        for option in [0, 1, 2, 3, -1] { XCTAssertEqual(LimeText.convert("", option), "") }
        XCTAssertEqual(LimeText.convert("頭髮", 3), "頭髮", "a wrong option")
        XCTAssertEqual(LimeText.convert("頭髮", -1), "頭髮", "a wrong option")
        XCTAssertEqual(LimeText.convert("頭\0髮", 1), "头\0发")
        for length in [1, 63, 64, 65, 127, 128, 129, 255, 256, 257, 20000] {
            XCTAssertEqual(LimeText.convert(String(repeating: "發", count: length), 1), String(repeating: "发", count: length))
            XCTAssertEqual(LimeText.convert(String(repeating: "𠮷", count: length), 2), String(repeating: "𠮷", count: length))
        }
    }

    func testEmojiGiveTheExpectedResults() throws {
        let emoji = try session()
        var count = 0
        for mode in ["candidate", "panel"] {
            for fields in try rows(cases, mode) {
                check(emoji, mode, fields[1], after: fields[2], fields[3])
                count += 1
            }
        }
        XCTAssertEqual(count, 40)
    }

    func testNamesOfCountriesGiveTheResultsOfLimeCore() throws {
        let emoji = try session()
        var count = 0
        for mode in ["candidate", "panel"] {
            for fields in try rows(flagCases, mode) {
                let hasFlags = fields[3] == "-"
                emoji.showOnly { hasFlags || !isFlagOfCountry($0) }
                check(emoji, mode, fields[1], after: fields[2], fields[4])
                count += 1
            }
        }
        XCTAssertEqual(count, 108)
    }

    func testGroupsHaveEveryEmojiOneTime() throws {
        let pages = datasource.loadEmojiCategoryPages().map { $0.map(\.word) }
        XCTAssertEqual(pages.map(\.count), groupSizes)
        let rows = try rows(cases, "group")
        XCTAssertEqual(rows.count, LimeEmoji.groups.count)
        for fields in rows {
            let page = pages[try XCTUnwrap(Int(fields[1]))]
            XCTAssertEqual([String(page.count), page.first, page.last], [fields[2], fields[3], fields[4]])
        }
        XCTAssertEqual(Set(pages.joined()).count, 1914)
        XCTAssertEqual(try session().group(9), [], "a wrong group")
    }

    func testEmojiThatThePhoneCannotShowAreInNoList() throws {
        let emoji = try XCTUnwrap(LimeEmoji.shared)
        datasource.recordEmojiUsage("🛬", timestampSeconds: 1000)
        datasource.recordEmojiUsage("🐯", timestampSeconds: 500)
        emoji.showOnly { $0 != "🛬" && $0 != "✈️" }
        XCTAssertEqual(recent(), ["🐯"])
        XCTAssertEqual(candidates("飛機").prefix(6), ["🧑‍✈️", "🛫", "😘", "👨‍✈️", "👩‍✈️", "🕊️"])
        XCTAssertEqual(candidates("飛機").count, 8, "the place of a hidden one is not lost")
        XCTAssertEqual(datasource.searchEmoji("飛機", locale: .tw, limit: 80).map(\.word), ["🧑‍✈️", "🛫"])
        XCTAssertEqual(datasource.loadEmojiCategoryPages()[4].count, groupSizes[4] - 2)

        emoji.showOnly { _ in false }
        XCTAssertEqual(recent(), ["🛬", "🐯"], "a system without 😀 gives no true answer, so LIME shows all")
        XCTAssertEqual(datasource.loadEmojiCategoryPages()[4].count, groupSizes[4])
    }

    func testThePhoneSaysWhatItCanShow() throws {
        for one in ["😀", "❤️", "❤", "🇹🇼", "👩‍✈️", "#️⃣", "👩‍❤️‍👨"] { XCTAssertTrue(LimeEmoji.canShow(one), one) }
        // No font has the first one, and the others are two pictures beside each other.
        for one in ["\u{10FFFD}", "👨‍🐯", "🇽🇽"] { XCTAssertFalse(LimeEmoji.canShow(one), one) }

        let start = ProcessInfo.processInfo.systemUptime
        try XCTUnwrap(LimeEmoji.shared).showOnly(LimeEmoji.canShow)
        let time = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
        let count = datasource.loadEmojiCategoryPages().joined().count
        NSLog("LimeTextTest: this system shows \(count) of 1914 emoji, asked in \(time) ms")
        // iOS 16 is the oldest one for LIME.
        XCTAssertGreaterThan(count, 1700)
    }

    func testAnEmojiOfTheCandidateBarIsCountedOnce() throws {
        let search = SearchServer(db: datasource)
        let emoji = Mapping(id: 0, code: "飛機", word: "🛬", score: 0, baseScore: 0, recordType: Mapping.RecordType.emoji)
        let word = Mapping(id: 1, code: "z", word: "飛機", score: 0, baseScore: 0, recordType: Mapping.RecordType.exactMatchToCode)
        XCTAssertEqual(search.loadRecentEmoji(8).map(\.word), [])
        search.countPickedEmoji(emoji)
        search.countPickedEmoji(word)
        XCTAssertEqual(search.loadRecentEmoji(8).map(\.word), ["🛬"])
        XCTAssertEqual(try datasource.emojiUserCountForTest(value: "🛬"), 1)
        XCTAssertEqual(try datasource.emojiUserCountForTest(value: "飛機"), 0)

        // Each pick of the bar goes through commitTyped, and one of the panel through commitEmoji.
        let source = try String(contentsOf: repository.appendingPathComponent("LimeIME-iOS/LimeKeyboard/KeyboardViewController.swift"), encoding: .utf8)
        XCTAssertEqual(source.components(separatedBy: "searchServer?.countPickedEmoji(candidate)").count, 2)
        let commit = try XCTUnwrap(source.components(separatedBy: "private func commitTyped() {").last?.components(separatedBy: "\n    }").first)
        XCTAssertTrue(commit.contains("searchServer?.countPickedEmoji(candidate)"))
    }

    func testOddTextGivesNoEmojiAndNoError() throws {
        let emoji = try session()
        for text in ["", " ", "\0", "\n", "，。", "%", "\"", "*"] {
            XCTAssertEqual(emoji.candidates(text, limit: 8), [], text)
            XCTAssertEqual(emoji.panel(text, limit: 8), [], text)
        }
        XCTAssertEqual(emoji.panel("OR", limit: 8), emoji.panel("or", limit: 8), "a word of FTS is a normal word")
        // A user can paste a long text into the search field.
        XCTAssertEqual(emoji.panel(String(repeating: "飛機", count: 50000), limit: 8), [])
        XCTAssertEqual(emoji.panel("x" + String(repeating: "𠮷", count: 100), limit: 8), [])
    }

    func testWhatTheUserPicksChangesTheOrderAtOnce() throws {
        XCTAssertEqual(recent(), [])
        XCTAssertEqual(candidates("飛機").first, "🧑‍✈️")

        datasource.recordEmojiUsage("🛬", timestampSeconds: 1000)
        XCTAssertEqual(candidates("飛機").first, "🛬")
        datasource.recordEmojiUsage("✈️", timestampSeconds: 2000)
        datasource.recordEmojiUsage("🛬", timestampSeconds: 3000)
        datasource.recordEmojiUsage("🐯", timestampSeconds: 2500)

        XCTAssertEqual(recent(), ["🛬", "🐯", "✈️"])
        XCTAssertEqual(candidates("飛機").prefix(4), ["🛬", "✈️", "🧑‍✈️", "🛫"])
        XCTAssertEqual(datasource.searchEmoji("飛機", locale: .tw, limit: 80).map(\.word), ["🛬", "✈️", "🧑‍✈️", "🛫"])
        XCTAssertEqual(datasource.loadRecentEmoji(limit: 1).map(\.word), ["🛬"])
        XCTAssertEqual(try usedRows(), ["✈️|2000|1", "🐯|2500|1", "🛬|3000|2"])
    }

    /// A later version of LIME can know it.
    func testEmojiThatLimeCoreDoesNotKnowKeepsItsCount() throws {
        datasource.recordEmojiUsage("🂡", timestampSeconds: 1000)
        datasource.recordEmojiUsage("🂡", timestampSeconds: 2000)
        datasource.recordEmojiUsage("🐯", timestampSeconds: 1500)

        XCTAssertEqual(recent(), ["🐯"])
        XCTAssertEqual(try usedRows(), ["🐯|1500|1", "🂡|2000|2"])
    }

    /// After a restore, the recent emoji are the ones of the backup.
    func testNewFileBringsItsRecentEmoji() throws {
        datasource.recordEmojiUsage("🐯", timestampSeconds: 1000)
        XCTAssertEqual(recent(), ["🐯"])

        try edit("UPDATE emoji_user SET value = '🛬'")
        XCTAssertEqual(recent(), ["🛬"])
        XCTAssertEqual(candidates("飛機").first, "🛬")

        // An older database does not have the table before the first use.
        try edit("DROP TABLE emoji_user")
        XCTAssertEqual(recent(), [])
        datasource.recordEmojiUsage("🐯", timestampSeconds: 1000)
        XCTAssertEqual(recent(), ["🐯"])
    }

    // MARK: Helpers

    /// A session of its own, so that these uses do not reach the shared one
    private func session() throws -> LimeEmoji {
        let bin = try NSData(contentsOf: repository.appendingPathComponent("native/lime-core/src/emoji/emoji.bin"), options: .mappedIfSafe)
        return try XCTUnwrap(LimeEmoji(bin))
    }

    private func isFlagOfCountry(_ emoji: String) -> Bool {
        let scalars = emoji.unicodeScalars.map(\.value)
        // Two letters, or the black flag with the tags of England, Scotland or Wales
        return (0x1F1E6...0x1F1FF).contains(scalars[0]) || scalars[0] == 0x1F3F4 && scalars.count > 4
    }

    private func check(_ emoji: LimeEmoji, _ mode: String, _ text: String, after used: String, _ expected: String) {
        emoji.setUsed(list(used).enumerated().map { (emoji: $1, lastUsed: Int64(1000 - $0)) })
        let found = mode == "panel" ? emoji.panel(text, limit: 8) : emoji.candidates(text, limit: 8)
        XCTAssertEqual(found, list(expected), "\(mode) \(text) after \(used)")
    }

    private func candidates(_ text: String) -> [String] { datasource.findEmojiForCandidate(text, locale: .tw, limit: 8).map(\.word) }

    private func recent() -> [String] { datasource.loadRecentEmoji(limit: 32).map(\.word) }

    private func edit(_ statement: String) throws {
        try datasource.whileClosed {
            var configuration = Configuration()
            configuration.foreignKeysEnabled = false // as LimeDB
            let queue = try DatabaseQueue(path: file.path, configuration: configuration)
            try queue.write { try $0.execute(sql: statement) }
            try queue.close()
        }
    }

    private func usedRows() throws -> [String] {
        try DatabaseQueue(path: file.path).read {
            try String.fetchAll($0, sql: "SELECT value||'|'||last_used||'|'||use_count FROM emoji_user ORDER BY last_used")
        }
    }

    private func list(_ field: String) -> [String] { field == "-" ? [] : field.components(separatedBy: " ") }

    private func rows(_ file: String, _ kind: String) throws -> [[String]] {
        try lines(file).map { $0.components(separatedBy: "\t") }.filter { $0[0] == kind }
    }

    private func lines(_ file: String) throws -> [String] {
        try String(contentsOf: repository.appendingPathComponent(file), encoding: .utf8)
            .replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
    }
}

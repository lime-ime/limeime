import XCTest
import CLime
@testable import LimeMacCore

class Fixture: XCTestCase {
    var folder: URL!
    var database: URL!
    var model: Model!

    override func setUpWithError() throws {
        let env = ProcessInfo.processInfo.environment
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let seed = env["LIME_DATABASE"].map { URL(fileURLWithPath: $0) }
            ?? root.appendingPathComponent("build/macos/LIME.app/Contents/Resources/lime.db")
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("LIME 測試𠀀-" + UUID().uuidString)
        database = try Database.prepare(seed: seed, directory: folder)
        model = try Model(file: database)
    }

    override func tearDownWithError() throws {
        model = nil
        if let folder, FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.removeItem(at: folder)
        }
    }

    func uses(_ context: String, _ word: String) -> Int32 {
        var result = LimeDeskEntry()
        XCTAssertEqual(lime_model_begin(model.handle), 1)
        defer { lime_model_end(model.handle) }
        let status = context.withText { key in
            word.withText { lime_model_lookup(model.handle, key, $0, &result) }
        }
        XCTAssertEqual(status, 1)
        return result.uses
    }
}

final class CoreTests: Fixture {
    func testSeedNeverReplacesAnExistingProfile() throws {
        let url = try Database.prepare(seed: folder.appendingPathComponent("missing"), directory: folder)
        XCTAssertEqual(url, database)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["lime.db"])
    }

    func testSuppliedOrderAndMetadata() {
        XCTAssertEqual(model.info("phonetic", "endkey"), "3467")
        XCTAssertEqual(model.info("array", "selkey"), "1234567890")
        XCTAssertEqual(model.words("phonetic", "su3").prefix(3), ["你", "妳", "擬"])
        XCTAssertEqual(model.words("phonetic_symbol", "`").count, 1129)
        XCTAssertEqual(model.array("w1").first, "，")
        XCTAssertEqual(model.array("a", mode: LimeDeskArrayPreview).last, "要")
        XCTAssertEqual(model.words("cj", "aa"), ["昌", "昍", "𭥗"])
    }

    func testNextWords() throws {
        let engine = try NextWords(file: database)
        let ready = expectation(description: "next words")
        engine.request("中華", last: 2) { words in
            XCTAssertTrue(words.contains("民國") || words.contains("電信"))
            ready.fulfill()
        }
        wait(for: [ready], timeout: 5)
    }

    func testRecalculateAndApply() throws {
        let buffer = try XCTUnwrap(SmartBuffer(model: model, phonetic: true, before: ""))
        for key in ["rup", "wu0", "wu0", "fu4", "cp3", "cl3"] {
            XCTAssertTrue(buffer.insert(key: key, words: model.words("phonetic", key)))
        }
        XCTAssertEqual(buffer.text, "今天天氣很好")
        XCTAssertEqual(buffer.caret, 6)
        XCTAssertNil(buffer.learning())
        buffer.move(0)
        XCTAssertEqual(buffer.caret, 1)
        XCTAssertTrue(buffer.erase(forward: true))
        XCTAssertEqual(buffer.count, 5)
    }

    func testCorrectionKeepsOrderAndPrivateFieldsDoNotLearn() throws {
        let initial = model.words("phonetic", "su3")
        let baseline = uses("@su3", "妳")
        for privateField in [true, false] {
            let connection = try Model(file: database, readOnly: privateField)
            let buffer = try XCTUnwrap(SmartBuffer(model: connection, phonetic: true, before: ""))
            for key in ["su3", "cl3"] {
                XCTAssertTrue(buffer.insert(key: key, words: connection.words("phonetic", key)))
            }
            buffer.move(0)
            _ = buffer.openMenu()
            let index = try XCTUnwrap(buffer.menu.firstIndex { $0.text == "妳" })
            XCTAssertTrue(buffer.choose(index))
            XCTAssertEqual(buffer.text, "妳好")
            if privateField {
                XCTAssertNil(buffer.learning())
                XCTAssertEqual(uses("@su3", "妳"), baseline)
            } else {
                let records = try XCTUnwrap(buffer.learning())
                XCTAssertFalse(records.write(to: try Model(file: database, readOnly: true)))
                XCTAssertTrue(records.write(to: model))
                XCTAssertGreaterThan(uses("@su3", "妳"), baseline)
            }
        }
        model = try Model(file: database)
        XCTAssertEqual(model.words("phonetic", "su3"), initial)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["lime.db"])
    }
}

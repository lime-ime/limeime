import XCTest
@testable import LimeMacCore

final class UpgradeTests: Fixture {
    func testNewerModelReachesAnExistingDatabaseAndKeepsLearning() throws {
        let seed = folder.appendingPathComponent("seed")
        try FileManager.default.copyItem(at: database, to: seed)
        let profile = folder.appendingPathComponent("profile")
        let file = try Database.prepare(seed: seed, directory: profile)
        func value(_ sql: String) throws -> String? { try Database.sql(file, [sql]) }
        let current = try XCTUnwrap(value("SELECT value FROM metadata WHERE key='ngram_data'"))
        let score = try XCTUnwrap(value("SELECT basescore FROM ngram WHERE context='' AND word='的'"))

        // An older model: another score, a row that the newer model does not have, and the older number.
        try Database.sql(file, ["UPDATE ngram SET basescore=basescore-5 WHERE context='' AND word='的'",
                                "INSERT INTO ngram(context,word,basescore) VALUES('舊詞','甲',-3)",
                                "UPDATE metadata SET value='\(Int(current)! - 1)' WHERE key='ngram_data'"])
        XCTAssertTrue(Learning(pick: .init(before: "龘", word: "靐")).write(to: try Model(file: file)))
        let learned = "SELECT group_concat(context||word||userscore) FROM ngram WHERE userscore<>0"
        let before = try XCTUnwrap(value(learned))

        XCTAssertTrue(Database.upgradeModel(file, seed: seed))
        XCTAssertEqual(try value("SELECT value FROM metadata WHERE key='ngram_data'"), current)
        XCTAssertEqual(try value("SELECT basescore FROM ngram WHERE context='' AND word='的'"), score)
        XCTAssertEqual(try value("SELECT count(*) FROM ngram WHERE context='舊詞'"), "0")
        XCTAssertEqual(try value(learned), before)
        XCTAssertFalse(Database.damaged(file))
        XCTAssertEqual(try Model(file: file).words("phonetic", "su3").first, "你")
        // A second start has nothing to do.
        XCTAssertTrue(Database.upgradeModel(file, seed: seed))
        XCTAssertEqual(try value(learned), before)
    }
}

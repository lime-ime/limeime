import XCTest
import SQLite3
import Darwin

/// LD/QP regressions on the real keyboard extension: taps on visible keys and candidates in a
/// separate client app, then the rows that the extension saved in its own database.
/// See docs/LDQP_REGRESSION_GATE.md. Bug numbers refer to that map.
///
/// Run through scripts/ldqp_gate.py, which installs the client app. A new device needs English Settings.
/// Expected values are the agreed rules, not recordings of earlier behavior.
@MainActor
final class LDQPHostUITest: XCTestCase {

    private struct Row: Equatable, CustomStringConvertible {
        let code: String, word: String, score: Int
        init(_ code: String, _ word: String, _ score: Int) { self.code = code; self.word = word; self.score = score }
        var description: String { "\(code)/\(word)/\(score)" }
    }

    private let host = XCUIApplication(bundleIdentifier: "org.limeime.ldqphost")
    /// The LIME under test. `testTheTestVersionStandsBesideLime6` changes both.
    private var appID = "org.limeime", appName = "萊姆輸入法"
    private var keys: [Character: CGRect] = [:]
    /// A snapshot reports keyboard elements relative to the keyboard, not to the screen.
    private var keyboardOrigin = CGPoint.zero
    /// The keyboard process that startSession started.
    private var keyboardProcess: Int32?

    /// Real readings and base scores from Database/phonetic.zip, in table order.
    private static let dictionary: [(code: String, word: String, base: Int)] = [
        ("bj3", "女", 11623), ("c96", "孩", 3755), ("cl3", "好", 41078), ("j03", "晚", 2969),
        ("j3", "五", 5727), ("s", "ㄋ", 0), ("sm3", "女", 11623), ("su3", "你", 43541),
        ("su6", "尼", 863), ("u", "一", 120245), ("wu0", "天", 27164),
    ]

    override func setUp() async throws {
        continueAfterFailure = false
        try enableKeyboardOnNewDevice()
    }

    /// This test does not count. The gate runs it before the others, until it has passed twice in a row: on a new simulator
    /// Settings, the import of the table and the first start of the keyboard are slow, and then XCUITest itself fails.
    func testWarmUp() throws {
        try configure()
        try reset()
        startSession()
        type("s")
        endInput()
        host.terminate()
        host.launch()
        XCTAssertTrue(host.textFields["ldqp_field"].waitForExistence(timeout: 20), "the test app did not start again")
        host.terminate()
    }

    // MARK: Scenarios

    /// Bugs 3, 4, 10, 22 and paths LD/QP: the pick takes only its own keys and both codes are saved.
    func testTonedFrontPickKeepsSuffixAndSavesPhrase() throws {
        try configure()
        try reset()
        startSession()
        type("su3cl3")
        XCTAssertTrue(candidates().contains("你"), "\(candidates())")
        pick("你")
        XCTAssertEqual(text(), "你cl3")
        XCTAssertEqual(candidates().first, "好")
        pick("好")
        XCTAssertEqual(text(), "你好")
        endInput()
        try expectLearned([Row("sc", "你好", 1), Row("sucl", "你好", 1)])
        XCTAssertEqual(try score("cl3", "好"), 1)
        XCTAssertEqual(try score("su3", "你"), 0, "a front pick adds no score")
    }

    /// Bug 4.
    func testShortSuffixSurvivesFrontPick() throws {
        try configure()
        try reset()
        startSession()
        type("suc")
        pick("你")
        XCTAssertEqual(text(), "你c")
    }

    /// Bug 10: the old front must not stay in the list for the rest. More rows would hide it.
    func testFrontPickDropsRuntimeHistory() throws {
        try configure()
        try reset(only: ["你", "好", "天"])
        startSession()
        type("suclwu0")
        pick("你")
        XCTAssertEqual(text(), "你clwu0")
        let list = candidates()
        XCTAssertEqual(list.first, "好", "\(list)")
        XCTAssertFalse(list.contains { $0.hasPrefix("你") }, "\(list)")
    }

    /// Bugs 11 and 12: an erased remainder closes the open phrase.
    func testBackspaceToEmptyClosesPhrase() throws {
        try configure()
        try reset()
        startSession()
        type("suclwu0")
        pick("你")
        backspace(5)
        XCTAssertEqual(text(), "你")
        type("wu0")
        pick("天")
        XCTAssertEqual(text(), "你天")
        endInput()
        try waitForScore("wu0", "天", 1)
        try expectLearned([])
    }

    /// Bug 2 plus cold QP recall: the picked reading is saved, not the first row of the character.
    func testPickedReadingIsLearnedAndRecalledCold() throws {
        try configure(smart: false)
        try reset()
        startSession()
        type("smc9")
        pick("女")
        XCTAssertEqual(text(), "女c9")
        type("6")
        pick("孩")
        endInput()
        try expectLearned([Row("sc", "女孩", 1), Row("smc9", "女孩", 1)])
        startSession()
        type("sc")
        XCTAssertEqual(candidates().first, "女孩")
    }

    /// Bug 1 control: learning an existing phrase again raises its score.
    func testRepeatedPhraseRaisesScore() throws {
        try configure(smart: false)
        try reset()
        for round in 1...2 {
            startSession()
            type("su3cl3")
            pick("你")
            pick("好")
            endInput()
            try expectLearned([Row("sc", "你好", round), Row("sucl", "你好", round)])
        }
    }

    /// Bug 9: one standard row for every tone spelling, found cold.
    func testRuntimePhraseIsFoundByBothSpellings() throws {
        try configure()
        try reset()
        startSession()
        type("su3cl3")
        XCTAssertEqual(candidates().first, "你好")
        pick("你好")
        XCTAssertEqual(text(), "你好")
        endInput()
        // Path 3 QP rows are deferred, so sc/你好 is intentionally absent.
        try expectLearned([Row("sucl", "你好", 1)])
        for smart in [true, false] {
            try configure(smart: smart)
            for spelling in ["su3cl3", "sucl"] {
                startSession()
                type(spelling)
                record("\(spelling) smart=\(smart)")
                XCTAssertEqual(candidates().first, "你好", "\(spelling) smart=\(smart)")
            }
        }
        try expectLearned([Row("sucl", "你好", 1)])
    }

    /// Bug 13: a repeated input rebuilds the history, so its pick is learned.
    func testRepeatedInputStillLearns() throws {
        try configure()
        try reset()
        startSession()
        type("sucl")
        XCTAssertEqual(candidates().first, "你好")
        backspace(4)
        XCTAssertEqual(text(), "")
        type("sucl")
        pick("你好")
        endInput()
        try expectLearned([Row("sucl", "你好", 1)])
    }

    /// Bug 15: equal LD and QP codes are written once.
    func testEqualCodesAreSavedOnce() throws {
        try configure(smart: false)
        try reset()
        startSession()
        type("uj")
        pick("一")
        XCTAssertEqual(text(), "一j")
        pick("五")
        endInput()
        try expectLearned([Row("uj", "一五", 1)])
    }

    /// Bug 23: a learned phrase starts a longer runtime phrase.
    func testLearnedPhraseExtends() throws {
        try configure()
        try reset(learned: [Row("sucl", "你好", 1)])
        startSession()
        type("suclwu0")
        XCTAssertEqual(candidates().first, "你好天")
    }

    /// End of input closes an open phrase.
    func testEndInputDiscardsOpenPhrase() throws {
        try configure()
        try reset()
        startSession()
        type("sucl")
        pick("你")
        XCTAssertEqual(text(), "你cl")
        endInput()
        startSession()
        type("wu0")
        pick("天")
        endInput()
        try waitForScore("wu0", "天", 1)
        try expectLearned([])
    }

    /// Bugs 3 and 8 on ETEN 41, with the value that the layout picker stored until 6.1.38.
    func testEtenKeepsSuffixAndSavesStandardKeys() throws {
        try configure(type: "phoneticet41")
        try reset()
        startSession()
        type("ne3hz3")
        XCTAssertEqual(candidates().first, "你好")
        pick("你")
        XCTAssertEqual(text(), "你hz3")
        XCTAssertEqual(candidates().first, "好")
        backspace(3)
        type("ne3hz3")
        pick("你好")
        endInput()
        try expectLearned([Row("sucl", "你好", 1)])
    }

    /// Bugs 8 and 14. Since LIME 7 the layouts with two meanings of a key have LD too: a pick leaves the other keys. LDQPHostTest.java has the same.
    func testHsuReadsTonesAndHasLD() throws { try dualLayout("hsu", toned: "nefhwf", plain: "nehw") }
    func testEten26ReadsTonesAndHasLD() throws { try dualLayout("eten26", toned: "nejhzj", plain: "nehz") }

    private func dualLayout(_ type: String, toned: String, plain: String) throws {
        try configure(type: type)
        try reset()
        startSession()
        self.type(plain)
        pick("你")
        XCTAssertEqual(text(), "你" + plain.dropFirst(2))
        pick("好")
        XCTAssertEqual(text(), "你好")
        self.type(toned)
        XCTAssertEqual(candidates().first, "你好", "\(candidates())")
        pick("你好")
        XCTAssertEqual(text(), "你好你好")
        endInput()
        try expectLearned([Row("sc", "你好", 1), Row("sucl", "你好", 1)])
        if type == "hsu" {
            startSession()
            self.type("xmf")
            XCTAssertEqual(candidates().first, "晚")
        }
    }

    /// The page of the layouts must not change how 許氏 is read, and the page of 注音 must not take the picked layout back.
    func testHsuWithAnotherLayoutIsStillReadAsHsu() throws {
        try configure(type: "hsu_symbol")
        let settings = XCUIApplication(bundleIdentifier: appID)
        settings.launch()
        func open(_ label: String) {
            let item = settings.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 15), "\(label):\n\(settings.debugDescription)")
            item.tap()
        }
        settings.tabBars.buttons["輸入法"].tap()
        open("注音")
        open("鍵盤佈局")
        open("LIME 預設鍵盤")
        let type = settings.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '許氏 (英文)' OR value CONTAINS '許氏 (英文)'")).firstMatch
        XCTAssertTrue(type.waitForExistence(timeout: 15), settings.debugDescription)
        Thread.sleep(forTimeInterval: 2) // The page wrote its own layout only after it was visible again.
        settings.terminate()

        settings.launch()
        settings.tabBars.buttons["輸入法"].tap()
        open("注音")
        let layout = settings.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'LIME 預設鍵盤' OR value CONTAINS 'LIME 預設鍵盤'")).firstMatch
        XCTAssertTrue(layout.waitForExistence(timeout: 15), settings.debugDescription)
        settings.terminate()

        try reset()
        startSession()
        self.type("nefhwf")
        XCTAssertEqual(candidates().first, "你好", "\(candidates())")
        backspace(6)
        endInput()
    }

    /// Review 1: the phrase replaces the lists of the same input that this keyboard process already has.
    func testLearnedPhraseAppearsWithoutRestart() throws {
        for (layout, toned, plain) in [("standard", "su3cl3", "sucl"), ("phoneticet41", "ne3hz3", "nehz")] {
            try configure(type: layout, smart: false)
            try reset()
            startSession()
            type(plain)
            XCTAssertFalse(candidates().contains("你好"), "\(candidates())")
            backspace(plain.count)
            type(toned)
            XCTAssertFalse(candidates().contains("你好"), "\(candidates())")
            pick("你")
            pick("好")
            endInput()
            try expectLearned([Row("sc", "你好", 1), Row("sucl", "你好", 1)])
            openField()
            for input in [toned, plain] {
                type(input)
                XCTAssertEqual(candidates().first, "你好", input)
                backspace(input.count)
            }
            endInput()
        }
    }

    /// Review 2: every way to cancel the rest of an input closes the open phrase, like Backspace does.
    func testCancelledInputClosesPhrase() throws {
        try configure()
        for exit in ["dismiss", "close", "english"] {
            try reset()
            startSession()
            type("suclwu0")
            pick("你")
            switch exit {
            case "dismiss": host.buttons["lime_candidate_bar_dismiss_button"].firstMatch.tap()
            case "close": host.keys["dismiss keyboard"].firstMatch.tap()
            default: key("123").tap()
            }
            Thread.sleep(forTimeInterval: 1)
            record("cancelled by \(exit)")
            if exit == "close" {
                XCTAssertTrue(waitUntil(5) { !self.isKeyboardVisible() }, "the keyboard is still visible")
                openField()
            } else if exit == "english" {
                let back = key("中")
                XCTAssertTrue(back.waitForExistence(timeout: 5), "no way back:\n\(host.debugDescription)")
                back.tap()
                XCTAssertTrue(key("123").waitForExistence(timeout: 5))
            }
            let before = text()
            type("wu0")
            pick("天")
            XCTAssertEqual(text(), before + "天", exit)
            endInput()
            try waitForScore("wu0", "天", 1)
            try expectLearned([])
        }
    }

    /// Review 3: the runtime phrase of ETEN takes its own keys only.
    func testEtenRuntimePhraseKeepsLaterKeys() throws {
        try configure(type: "phoneticet41")
        try reset(only: ["你", "好", "天"])
        startSession()
        type("ne3hz3t")
        pick("你好")
        XCTAssertEqual(text(), "你好t")
    }

    /// Review 4: the first character stays if only a later one has a tone.
    func testFrontStaysWhenOnlyLaterToneIsTyped() throws {
        try configure()
        try reset()
        for (input, rest) in [("suc3", "c3"), ("sucl3", "cl3"), ("sucl3wu0", "cl3wu0")] {
            startSession()
            type(input)
            pick("你")
            XCTAssertEqual(text(), "你" + rest)
        }
    }

    /// Review 6: picking a runtime phrase never lowers a saved score.
    func testRuntimePickKeepsHigherScore() throws {
        try configure()
        try reset(learned: [Row("sc", "你好", 30), Row("sucl", "你好", 30)])
        startSession()
        type("su3cl3")
        pick("你好")
        endInput()
        _ = waitUntil(4) { (try? self.score("sucl", "你好")) != 30 }
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(score("sucl", "你好")), 30)
        XCTAssertEqual(try score("sc", "你好"), 30)
    }

    /// Owner reports 1 and 2, with the real 注音連打 dictionary: LD of 植物, then the whole phrase in one pick.
    func testDictionaryPhraseTakesItsKeysAndFrontStays() throws {
        try importDictionary()
        startSession()
        type("56j4")
        reveal("植")
        pick("植")
        XCTAssertEqual(text(), "植j4")
        pick("物")
        XCTAssertEqual(text(), "植物")
        endInput()
        try expectScored([Row("5j", "植物", 1)])
        openField()
        for (input, rest) in [("56j4", ""), ("56j", ""), ("56j4w", "w")] {
            let before = text()
            type(input)
            reveal("植物")
            pick("植物")
            XCTAssertEqual(text(), before + "植物" + rest, input)
            backspace(rest.count)
        }
    }

    /// Second review H1: the first space becomes a part of the input, the second one picks the first candidate.
    func testSpaceTwicePicksFirstCandidate() throws {
        try importDictionary()
        for smart in [false, true] {
            try configure(smart: smart)
            startSession()
            for (input, word) in [("56j4", "植物"), ("su3cl3", "你好"), ("sucl", "你好"), ("su3", "你"), ("wu0", "天")] {
                let before = text()
                type(input + " ")
                XCTAssertEqual(candidates().first, word, input)
                record("space after \(input)")
                tap(try XCTUnwrap(keys[" "]))
                XCTAssertTrue(waitUntil(5) { self.text() == before + word }, "\(input) gave \(text())")
                Thread.sleep(forTimeInterval: 0.6)
            }
            // After a front pick, the rest keeps the space.
            let before = text()
            type("56j4 ")
            pick("植")
            XCTAssertEqual(text(), before + "植j4 ")
            tap(try XCTUnwrap(keys[" "]))
            XCTAssertTrue(waitUntil(5) { !self.text().contains("j4") }, text())
            endInput()
        }
    }

    /// Third review: two spaces commit the word that was highlighted before them, however fast they are typed.
    func testFastSpacesPickHighlightedCandidate() throws {
        try importDictionary()
        for smart in [false, true] {
            try configure(smart: smart)
            startSession()
            for (input, word) in [("ej/ru", "攻擊"), ("15", "標準"), ("su", "你"), ("sucl", "你好"), ("56j4", "植物")] {
                for fast in [true, false] {
                    let before = text()
                    type(input)
                    XCTAssertEqual(candidates().first, word, input)
                    let space = try XCTUnwrap(keys[" "])
                    if fast {
                        host.coordinate(withNormalizedOffset: .zero)
                            .withOffset(CGVector(dx: space.midX, dy: space.midY)).doubleTap()
                    } else {
                        tap(space)
                        Thread.sleep(forTimeInterval: 0.6)
                        XCTAssertEqual(candidates().first, word, "\(input) and a space")
                        tap(space)
                    }
                    XCTAssertTrue(waitUntil(5) { self.text() == before + word }, "\(input), fast \(fast), gave \(text())")
                    Thread.sleep(forTimeInterval: 0.6)
                }
            }
            endInput()
        }
    }

    /// Fourth review: the same with phrases that LIME builds itself. A new table each time, because a pick saves the phrase.
    func testSpaceKeepsRuntimePhrase() throws {
        for fast in [false, true] {
            try importDictionary("phonetic.zip", rows: 30000, smart: true)
            try execute("INSERT INTO related(pword,cword,score,basescore) VALUES('公','開',0,204),('開','賽',0,141),('公','開賽',0,85),"
                + "('行','員',0,96),('飛','行員',0,66)")
            startSession()
            for (input, word, learned) in [("sucl", "你好", "sucl"), ("eji6cj84", "國華", "ejicj8")] {
                let before = text()
                type(input)
                XCTAssertEqual(candidates().first, word, input)
                let space = try XCTUnwrap(keys[" "])
                if fast {
                    host.coordinate(withNormalizedOffset: .zero)
                        .withOffset(CGVector(dx: space.midX, dy: space.midY)).doubleTap()
                } else {
                    type(" ")
                    XCTAssertEqual(candidates().first, word, "\(input) and a space")
                    backspace(1)
                    XCTAssertEqual(candidates().first, word, "\(input) after Backspace")
                    type(" ")
                    XCTAssertEqual(candidates().first, word, "\(input) and a space again")
                    tap(space)
                }
                XCTAssertTrue(waitUntil(5) { self.text() == before + word }, "\(input), fast \(fast), gave \(text())")
                Thread.sleep(forTimeInterval: 0.6)
                let codes = "SELECT code, word, 0 FROM phonetic WHERE word = '\(word)'"
                XCTAssertTrue(waitUntil(8) { (try? self.query(codes))?.map(\.code) == [learned] }, "learned code of \(word)")
            }
            // A first tone builds its own phrase, and the next space picks it.
            // 油汙 has the typed reading of u.6j. 由於 needs another reading of 於, so it comes after (lime-core #13, rule 2).
            for (input, word) in [("wk4fm ", "特區"), ("u.6j ", "油汙"), ("u.6m6", "由於"), ("w9 vu84", "台下"), ("rup su06", "今年"),
                                  ("ej/ d9 n94", "公開賽"), ("zo c;6mp6", "飛行員")] {
                let before = text()
                type(input)
                XCTAssertEqual(candidates().first, word, input)
                if !input.hasSuffix(" ") { type(" ") }
                tap(try XCTUnwrap(keys[" "]))
                XCTAssertTrue(waitUntil(5) { self.text() == before + word }, "space after \(input) gave \(text())")
                Thread.sleep(forTimeInterval: 0.6)
            }
            endInput()
            Thread.sleep(forTimeInterval: 1)
            XCTAssertEqual(try query("SELECT code, word, 0 FROM phonetic WHERE code LIKE '% %'").count, 0, "codes with a space")
        }
    }

    /// A tone that is typed over: cl6 and then 3 is searched as cl3. The typed keys stay in the field.
    func testLastToneCounts() throws {
        for smart in [false, true] {
            try importDictionary("phonetic.zip", rows: 30000, smart: smart)
            startSession()
            type("cl63")
            XCTAssertEqual(text(), "cl63")
            expectFirst("好", "cl63")
            backspace(1)
            XCTAssertEqual(text(), "cl6")
            expectFirst("號", "cl63 and Backspace")
            type("3")
            pick("好")
            XCTAssertEqual(text(), "好")
            type("su3cl63")
            expectFirst(smart ? "你好" : "你", "su3cl63, smart \(smart)")
            pick("你")
            XCTAssertEqual(text(), "好你cl63")
            expectFirst("好", "the rest cl63")
            pick("好")
            XCTAssertEqual(text(), "好你好")
            // ㄋㄧ˙ has no character, so 你 stays within reach.
            type("su37")
            XCTAssertTrue(candidates().contains("你"), "\(candidates())")
            backspace(4)
            if smart {
                type("su63cl3")
                pick("你好")
                XCTAssertEqual(text(), "好你好你好")
            }
            endInput()
            let codes = "SELECT code, word, 0 FROM phonetic WHERE word = '你好' ORDER BY code"
            XCTAssertTrue(waitUntil(8) { (try? self.query(codes))?.map(\.code) == ["sc", "sucl"] }, "learned codes of 你好")
            XCTAssertEqual(try query("SELECT code, word, 0 FROM phonetic WHERE code GLOB '*[3467 ][3467 ]*'").count, 0, "codes with two tones")
        }
    }

    /// Second review M1: a picked phrase moves up for the next toned input of the same keyboard process, at every pick.
    func testPickedPhraseMovesUp() throws {
        try importDictionary()
        startSession()
        for (index, (word, score)) in [("職務", 1), ("植物", 1), ("植物", 2)].enumerated() {
            type("56j4")
            if index == 1 { XCTAssertEqual(candidates().first, "職務") }
            pick(word)
            try waitForScore("5j", word, score)
            Thread.sleep(forTimeInterval: 1)
        }
        type("56j4")
        XCTAssertEqual(candidates().first, "植物")
        // A phrase that is longer than the input takes all of it.
        backspace(4)
        let before = text()
        type("wu3m4cj")
        pick("體育會")
        XCTAssertEqual(text(), before + "體育會")
    }

    /// A tap, two spaces and Enter all count the use in the table. lime-core needs it there for the order of the next input.
    func testEveryWayToTakeAPhraseCounts() throws {
        try importDictionary()
        startSession()
        type("56j4")
        pick("職務")
        try waitForScore("5j", "職務", 1)
        for score in 2...3 {
            Thread.sleep(forTimeInterval: 1)
            let before = text()
            type(score == 2 ? "56j4 " : "56j4")
            XCTAssertEqual(candidates().first, "職務")
            if score == 2 {
                tap(try XCTUnwrap(keys[" "]))
            } else {
                let enter = host.keys.matching(NSPredicate(format: "label BEGINSWITH 'return'")).firstMatch
                XCTAssertTrue(enter.exists, host.debugDescription)
                enter.tap()
            }
            XCTAssertTrue(waitUntil(5) { self.text() == before + "職務" }, text())
            try waitForScore("5j", "職務", score)
        }
    }

    /// The main scenarios once more, with thousands of competing rows.
    func testDictionaryMainScenarios() throws {
        try importDictionary()
        // Related words after 好 once cancelled the search for the keys that the next pick left.
        try execute("INSERT INTO related(pword,cword,score,basescore) VALUES('好','像',0,200),('好','處',0,100)")
        startSession()
        type("su3cl3")
        XCTAssertEqual(candidates().first, "你好")
        pick("你")
        XCTAssertEqual(text(), "你cl3")
        pick("好")
        XCTAssertEqual(text(), "你好")
        expectFirst("像", "the related words")
        type("smc9")
        pick("女")
        XCTAssertEqual(text(), "你好女c9")
        expectFirst("還", "the rest c9")
        backspace(2)
        type("sm3c96")
        pick("女")
        XCTAssertEqual(text(), "你好女女c96")
        expectFirst("還", "the rest c96")
        pick("孩")
        endInput()
        // The erased rest closed its phrase, so 女孩 is learned once.
        try expectScored([Row("sc", "你好", 1), Row("sc", "女孩", 1), Row("smc9", "女孩", 1), Row("sucl", "你好", 1)])
        openField()
        for spelling in ["su3cl3", "sucl", "su3cl", "sucl3"] {
            let before = text()
            type(spelling)
            pick("你好")
            XCTAssertEqual(text(), before + "你好", spelling)
        }
    }

    /// Not in the gate: `i_noaccess` of the first builds runs it. iOS forbids the shared folder only on a phone, so this shows only what
    /// LIME itself does without the permission. A stop in the middle leaves the mark, and the next test switches the access on again.
    func testTypingWorksWithoutFullAccess() throws {
        try configure()
        /// What iOS tells the keyboard itself. It writes this each time that it appears.
        func expectAccess(_ expected: Bool) throws {
            let plist = try container("Data/PluginKitPlugin", id: "\(appID).keyboard") + "/Library/Preferences/\(appID).keyboard.plist"
            XCTAssertTrue(waitUntil(20) { NSDictionary(contentsOfFile: plist)?["keyboard_has_full_access"] as? Bool == expected },
                          "the keyboard does not say that Full Access is \(expected ? "on" : "off")")
        }
        func round(_ access: Bool) throws -> TimeInterval {
            try reset()
            startSession()
            try expectAccess(access)
            let start = Date()
            type("su3cl3")
            XCTAssertTrue(candidates().contains("你"), "\(candidates())")
            pick("你")
            pick("好")
            let time = Date().timeIntervalSince(start)
            XCTAssertEqual(text(), "你好")
            endInput()
            try expectLearned([Row("sc", "你好", 1), Row("sucl", "你好", 1)])
            openField() // It fails if the keyboard ended by itself.
            type("sc")
            XCTAssertEqual(candidates().first, "你好")
            endInput()
            return time
        }
        let with = try round(true)
        try switchFullAccessOff()
        let without = Result { try round(false) }
        try enableKeyboardOnNewDevice()
        // The next test must have it again.
        startSession()
        try expectAccess(true)
        endInput()
        let time = try without.get()
        note(String(format: "two picks with Full Access %.1f s, without %.1f s", with, time))
        XCTAssertLessThan(time, with + 3, "LIME waits for something without Full Access")
    }

    /// LIME 7 as the user gets it, in a build with the language model. Without its environment it does nothing.
    /// The pictures go into the folder tmp/first-run of the device.
    func testFirstRunOfLime7() throws {
        guard let name = ProcessInfo.processInfo.environment["LIME7_FIRST_RUN"], ["new", "lime6"].contains(name) else { throw XCTSkip("only for first_run.sh") }
        let folder = try deviceData() + "/tmp/first-run"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        var log = ""
        func say(_ text: String) {
            log += text + "\n"
            note(text)
            try? log.write(toFile: "\(folder)/\(name).txt", atomically: true, encoding: .utf8)
        }
        func picture(_ place: String) {
            try? host.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(folder)/\(name)-\(place).png"))
        }
        func uses(_ word: String, _ context: String = "") throws -> Int {
            try query("SELECT context, word, userscore FROM ngram WHERE context='\(context)' AND word='\(word)'").first?.score ?? 0
        }
        try configure()
        let start = Date()
        startSession()
        picture("1-opened")
        // The first keys at once, also while the model is still on its way.
        let isDone = { (try? self.query("SELECT key, value, 0 FROM metadata WHERE key='lime_first_start' AND CAST(value AS INTEGER)>0").isEmpty) == false }
        let hasCharacters = { self.candidates().contains("直") }
        let doneBefore = isDone(), typed = Date()
        for attempt in 1...20 {
            type("56")
            let isReady = hasCharacters()
            say(String(format: "56, attempt %d: %@, %.1f s, the first start had ended: before %@, after %@", attempt, "\(candidates().prefix(5))",
                       Date().timeIntervalSince(typed), "\(doneBefore)", "\(isDone())"))
            XCTAssertTrue(isReady, "the user cannot type with the tables, attempt \(attempt)")
            if isReady || attempt == 20 { break }
            backspace(2)
        }
        picture("1-typed-at-once")
        backspace(2)
        XCTAssertTrue(waitUntil(120) { isDone() }, "the first start of the keyboard did not end: \(syncState())")
        say(String(format: "the first start of the keyboard ended %.0f s after the start", Date().timeIntervalSince(start)))
        endInput()
        startSession()

        type("56j4")
        say("56j4: \(candidates())")
        picture("2-56j4")
        backspace(4)
        type("su3cl3")
        say("su3cl3: \(candidates())")
        picture("3-su3cl3")
        XCTAssertEqual(candidates().first, "你好")
        // The table of a new installation has no row 你好: lime-core builds it, and LIME counts its first character.
        let (counted, row) = name == "new" ? ("你", "@#phonetic/su3") : ("你好", "@#phonetic/su3cl3"), before = try uses(counted, row)
        if name == "lime6" { // the test database has these rows
            XCTAssertEqual(before, 3, "the row 你好 in ngram")
            XCTAssertEqual(try uses("你好"), 3, "the phrase 你好 in ngram")
            XCTAssertEqual(try uses("萊姆"), 2, "the own phrase in ngram")
            let pair = try query("SELECT context, word, userscore FROM ngram WHERE context='你好' AND word='世界'").first?.score
            XCTAssertEqual(pair, 5, "the own pair in ngram")
            XCTAssertEqual(try query("SELECT pword, cword, score FROM related WHERE pword='你好' AND cword='世界'").first?.score, 5, "the own pair in related")
            // Own pairs without a use: one without a number, and one with the number of a supplied row.
            for (first, next) in [("萊姆", "輸入法"), ("電", "萊姆")] {
                XCTAssertEqual(try query("SELECT pword, cword, score FROM related WHERE pword='\(first)' AND cword='\(next)'").count, 1, "\(first)\(next)")
            }
            let related = try query("SELECT 'related', 'all', count(*) FROM related").first?.score ?? 0
            XCTAssertLessThan(related, 100, "the supplied pairs are gone")
            backspace(6)
            for (keys, word) in [("56", "值"), ("x96aj3", "萊姆"), ("zz", "測試列")] {
                type(keys)
                say("\(keys): \(candidates())")
                picture("3-\(keys)")
                XCTAssertEqual(candidates().first, word)
                backspace(keys.count)
            }
            type("su3cl3")
        }
        pick("你好")
        XCTAssertEqual(text(), "你好")
        endInput()
        XCTAssertTrue(waitUntil(10) { (try? uses(counted, row)) == before + 1 }, "userscore of \(counted): \(before), then \((try? uses(counted, row)) ?? -1)")
        say("ngram.userscore of \(counted) in the lime.db of the keyboard: \(before), then \(try uses(counted, row))")

        openField() // the same process: closed and opened again
        let sentence = "rupwu0wu0fu4cp3cl3"
        type(sentence)
        let list = candidates()
        say("\(sentence): \(list)")
        picture("4-sentence")
        pick(try XCTUnwrap(list.first))
        say("the text after one pick: \(text())")
        picture("5-picked")
        backspace(text().count) // a tap on a text can put the cursor into its middle
        endInput()

        openField()
        type("sucl")
        say("sucl after it: \(candidates())")
        picture("6-again")
        XCTAssertEqual(candidates().first, "你好")
        endInput()

        let app = try container("Shared/AppGroup", id: "group.\(appID)")
        for (place, file) in [("keyboard", try databasePath()), ("app", app + "/lime.db")] {
            for row in try query("""
                SELECT 'ngram', 'all', count(*) FROM ngram UNION ALL SELECT 'ngram', 'model', count(basescore) FROM ngram
                UNION ALL SELECT 'ngram', 'learned', count(*) FROM ngram WHERE userscore<>0 UNION ALL SELECT 'related', 'all', count(*) FROM related
                UNION ALL SELECT 'phonetic', 'all', count(*) FROM phonetic
                """, at: file) { say("\(place): \(row)") }
        }
        var wrong: [String] = []
        for place in [app, try container("Data/PluginKitPlugin", id: "\(appID).keyboard"), try container("Data/Application", id: appID),
                      try container("Bundle/Application", id: appID)] {
            let files = FileManager.default.enumerator(atPath: place)?.compactMap { $0 as? String } ?? []
            XCTAssertFalse(files.isEmpty, place)
            wrong += files.filter { file in ["learning", "ld_model_1"].contains { (file as NSString).lastPathComponent.hasPrefix($0) } }
        }
        say("files with the name learning* or ld_model_1*: \(wrong)")
        XCTAssertEqual(wrong, [])
    }

    /// The user of an older LIME types with its keyboard, before `testUpdateFromLime6`. upgrade.sh installs that LIME. No other test ran before.
    func testUseOfLime6() throws {
        guard ProcessInfo.processInfo.environment["LIME7_FIRST_RUN"] == "use6" else { throw XCTSkip("only for upgrade.sh") }
        startSession()
        XCTAssertTrue(waitUntil(120) { (try? self.query("SELECT '', '', count(*) FROM phonetic").first?.score ?? 0) ?? 0 > 5000 }, "no table in the keyboard: \(syncState())")
        endInput()
        startSession()
        // The second word of a list, two times, and two characters that become a pair.
        for keys in ["su3", "su3", "5j/", "jp6"] {
            type(keys)
            let shown = candidates()
            note("\(keys): \(shown.prefix(5))")
            pick(try XCTUnwrap(keys == "su3" ? shown.first { $0 != "你" && $0.count == 1 } : shown.first))
        }
        endInput()
        Thread.sleep(forTimeInterval: 3)
        host.terminate()
        killKeyboard()
    }

    /// After LIME 7 replaced the older LIME. upgrade_check.py wrote the inputs with their first words, and it compares the databases later.
    func testUpdateFromLime6() throws {
        guard ProcessInfo.processInfo.environment["LIME7_FIRST_RUN"] == "after6" else { throw XCTSkip("only for upgrade.sh") }
        let folder = try deviceData() + "/tmp/first-run"
        let expected = try String(contentsOfFile: folder + "/expected.txt", encoding: .utf8).split(separator: "\n").map { $0.components(separatedBy: "\t") }
        XCTAssertGreaterThan(expected.count, 2)
        let app = try container("Shared/AppGroup", id: "group.\(appID)") + "/lime.db"
        func isDone(_ file: String) -> Bool {
            (try? query("SELECT key, value, 0 FROM metadata WHERE key='lime_first_start' AND CAST(value AS INTEGER)>0", at: file).isEmpty) == false
        }
        startSession()
        let keyboard = try databasePath()
        XCTAssertTrue(waitUntil(120) { isDone(keyboard) }, "the first start of the keyboard did not end: \(syncState())")
        endInput()
        let lime = XCUIApplication(bundleIdentifier: appID)
        lime.launch()
        XCTAssertTrue(waitUntil(120) { isDone(app) }, "the first start of the app did not end")
        Thread.sleep(forTimeInterval: 2)
        XCUIDevice.shared.press(.home)
        startSession()
        for row in expected {
            type(row[0])
            note("\(row[0]): \(candidates().prefix(5))")
            expectFirst(row[1], "after the update, \(row[0])")
            backspace(row[0].count)
        }
        try host.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder + "/after6.png"))
        endInput()
        startSession() // One more exchange between the app and the keyboard
        endInput()
        host.terminate()
        killKeyboard()
    }

    /// The app of the scheme "LIME 7 Test" beside an installed LIME 6: both keyboards are on, each has its own data, and the backup of LIME 6 brings the
    /// learned words. Only for the script that installs both apps. It runs the real page and the real file picker, because this build has no test arguments.
    func testTheTestVersionStandsBesideLime6() throws {
        guard ProcessInfo.processInfo.environment["LIME7_FIRST_RUN"] == "beside" else { throw XCTSkip("only for the script with both apps") }
        let old = (id: "org.limeime", name: "萊姆輸入法"), new = (id: "org.limeime.lime7", name: "LIME 7 測試")
        let data = try deviceData(), folder = data + "/tmp/first-run", settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        let expected = try String(contentsOfFile: folder + "/expected.txt", encoding: .utf8).split(separator: "\n").map { $0.components(separatedBy: "\t") }
        XCTAssertGreaterThan(expected.count, 2)
        func use(_ app: (id: String, name: String)) { (appID, appName) = app }
        func picture(_ name: String, _ app: XCUIApplication) throws {
            Thread.sleep(forTimeInterval: 1)
            try app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(folder)/beside-\(name).png"))
        }
        func see(_ element: XCUIElement, _ app: XCUIApplication, _ seconds: Double = 20) throws -> XCUIElement {
            guard element.waitForExistence(timeout: seconds) else { throw NSError(domain: "not there: \(element)\n\(app.debugDescription)", code: 1) }
            return element
        }
        /// All that LIME 6 has of the user, in the app and in the keyboard
        func dataOfLime6() throws -> [[Row]] {
            use(old)
            defer { use(new) }
            return try [container("Shared/AppGroup", id: "group.\(appID)") + "/lime.db", databasePath()].map { file in
                try query("SELECT code, word, score FROM phonetic WHERE score > 0", at: file) + query("SELECT pword, cword, score FROM related WHERE score > 0 AND cword IS NOT NULL", at: file)
                    + query("SELECT 'all', 'rows', count(*) FROM phonetic", at: file)
            }
        }
        /// Goes on with the globe until the keyboard of this app has a process and shows its keys.
        func openKeyboard(_ app: (id: String, name: String)) throws {
            use(app)
            let bundle = try container("Bundle/Application", id: appID)
            startSession()
            for attempt in 0..<6 where !processes(Self.keyboardProgram, in: bundle) {
                let tip = host.buttons["Continue"] // iOS shows it after the first change of the keyboard. It covers the keys.
                if tip.exists { tip.tap() }
                let globe = host.buttons.matching(NSPredicate(format: "label ==[c] 'Next keyboard' OR label == 'Emoji'")).firstMatch
                // A slow tap goes back to the last keyboard, so with three keyboards only the list reaches each of them.
                if attempt % 2 == 0 { globe.press(forDuration: 1.2) } else { globe.tap() }
                let item = host.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", app.name)).firstMatch
                if attempt % 2 == 0, item.waitForExistence(timeout: 2) { item.tap() }
                Thread.sleep(forTimeInterval: 2)
            }
            XCTAssertTrue(processes(Self.keyboardProgram, in: bundle), "the keyboard of \(app.name) does not start")
            selectLIME()
            Thread.sleep(forTimeInterval: 2)
            keyboardProcess = processes(Self.keyboardProgram).first
        }

        use(new)
        try enableKeyboardOnNewDevice()
        settings.launch()
        for label in ["General", "Keyboard", "Keyboards"] { open(label, in: settings) }
        for app in [old, new] { XCTAssertTrue(settings.cells["\(app.id).keyboard"].waitForExistence(timeout: 10), app.name) }
        try picture("1-both-keyboards", settings)
        settings.terminate()

        // LIME 6 writes its own backup. Then it goes to the place that the user sees in Files.
        try openKeyboard(old)
        endInput()
        let lime6 = XCUIApplication(bundleIdentifier: old.id)
        lime6.launchArguments = ["-limeUITestBackupColdToDocuments", "1"]
        lime6.launch()
        try see(lime6.buttons["資料庫"].firstMatch, lime6).tap()
        let save = try see(lime6.buttons["備份資料庫"].firstMatch, lime6)
        XCTAssertTrue(waitUntil(30) { save.isEnabled }, lime6.debugDescription)
        save.tap()
        _ = try see(lime6.staticTexts["backup_done"], lime6, 60)
        lime6.terminate()
        let files = try container("Shared/AppGroup", id: "group.com.apple.FileProvider.LocalStorage") + "/File Provider Storage", name = "lime6-backup"
        try FileManager.default.createDirectory(atPath: files, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(atPath: "\(files)/\(name).zip")
        use(old)
        try FileManager.default.copyItem(atPath: container("Data/Application", id: appID) + "/Documents/lime_backup.zip", toPath: "\(files)/\(name).zip")
        let before = try dataOfLime6()
        XCTAssertGreaterThan(before[0].count, 3)

        use(new)
        let app = XCUIApplication(bundleIdentifier: new.id)
        app.launch()
        try picture("2-app", app)
        try see(app.buttons["資料庫"].firstMatch, app).tap()
        try see(app.buttons["還原資料庫"].firstMatch, app).tap()
        try see(app.alerts.buttons["還原"], app).tap()
        let file = app.cells.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        for place in ["Browse", "On My iPhone"] where !file.waitForExistence(timeout: 5) {
            let item = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", place)).allElementsBoundByIndex.last
            item?.tap()
        }
        try picture("3-backup", app)
        try see(file, app).tap()
        let live = try container("Shared/AppGroup", id: "group.\(appID)") + "/lime.db"
        XCTAssertTrue(waitUntil(120) {
            (try? query("SELECT '', '', count(*) FROM phonetic", at: live).first?.score ?? 0) ?? 0 > 5000
                && (try? query("SELECT key, value, 0 FROM metadata WHERE key='lime_first_start' AND CAST(value AS INTEGER)>0", at: live).isEmpty) == false
        }, "the backup is not there:\n\(app.debugDescription)")
        XCTAssertTrue(app.staticTexts["資料庫還原完成"].waitForExistence(timeout: 60), app.debugDescription)
        try picture("4-restored", app)
        try see(app.buttons["輸入法"].firstMatch, app).tap()
        try picture("5-input-methods", app)
        XCUIDevice.shared.press(.home)
        try picture("6-home", XCUIApplication(bundleIdentifier: "com.apple.springboard"))

        try openKeyboard(new)
        XCTAssertTrue(waitUntil(60) { (try? query("SELECT '', '', count(*) FROM phonetic").first?.score ?? 0) ?? 0 > 5000 }, "no tables in the keyboard: \(syncState())")
        endInput()
        try openKeyboard(new)
        for row in expected {
            type(row[0])
            expectFirst(row[1], "a learned word of LIME 6, \(row[0])")
            if row == expected.first { try picture("7-learned-word", host) }
            backspace(row[0].count)
        }
        let uses = "SELECT context, word, userscore FROM ngram WHERE context='@#phonetic/su3' AND word='你'", count = try query(uses).first?.score ?? 0
        type("su3")
        pick("你")
        endInput()
        XCTAssertTrue(waitUntil(10) { (try? query(uses).first?.score) == count + 1 }, "the pick in LIME 7")
        XCTAssertEqual(try dataOfLime6(), before, "LIME 7 changed the data of LIME 6")

        try openKeyboard(old)
        type(expected[0][0])
        expectFirst(expected[0][1], "LIME 6 still works")
        try picture("8-lime6", host)
        endInput()
    }

    /// The lists and the pages of the table editor have no number, for an input table and for the related words.
    func testTheTableEditorShowsNoNumber() throws {
        guard let name = ProcessInfo.processInfo.environment["LIME7_FIRST_RUN"], name.hasPrefix("editor") else { throw XCTSkip("only for editor.sh") }
        let folder = try deviceData() + "/tmp/first-run"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try configure()
        let app = XCUIApplication(bundleIdentifier: appID)
        var wrong: [String] = [] // So all pictures are there also if a page has a number
        func picture(_ page: String) throws {
            Thread.sleep(forTimeInterval: 1)
            try app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(folder)/\(name)-\(page).png"))
        }
        func see(_ element: XCUIElement) throws -> XCUIElement {
            guard element.waitForExistence(timeout: 20) else { throw NSError(domain: "not there: \(element)\n\(app.debugDescription)", code: 1) }
            return element
        }
        func field(_ start: String) -> XCUIElement { app.textFields.matching(NSPredicate(format: "placeholderValue BEGINSWITH %@", start)).firstMatch }
        func checkPage(_ page: String) throws {
            try picture(page)
            if app.staticTexts["分數"].exists { wrong.append("\(page): 分數") }
            let signs = app.buttons.matching(NSPredicate(format: "identifier IN {'minus.circle', 'plus.circle'}")).count
            if signs > 0 { wrong.append("\(page): \(signs) buttons for a number") }
        }
        func checkList(_ page: String, _ text: String) throws {
            _ = try see(app.staticTexts[text].firstMatch)
            try picture(page)
            // The code of a row can be a number, so the columns count.
            let columns = app.cells.containing(.staticText, identifier: text).firstMatch.staticTexts.allElementsBoundByIndex.map(\.label)
            if columns.count != 2 { wrong.append("\(page): \(columns)") }
        }
        for (page, rows, list, fields, texts) in [("table", "注音", "瀏覽 / 編輯資料表", ["字根", "文字"], ["zzz", "測試列", "測試行"]),
                                                  ("related", "關聯字庫", "瀏覽 / 編輯關聯字庫", ["詞彙", "關聯字"], ["萊姆", "輸入", "鍵盤"])] {
            app.terminate()
            app.launchArguments = ["-limeUITestForceLiveEditing", "1"]
            app.launch()
            try see(app.buttons["輸入法"].firstMatch).tap()
            // The heading of the list has the same words as the row 關聯字庫.
            if page == "related" { try see(app.buttons[rows].firstMatch).tap() } else { open(rows, in: app) }
            open(list, in: app)
            if page == "table" { try checkList("table-1-all", "ㄝ") }
            try see(app.navigationBars.buttons.matching(NSPredicate(format: "identifier == 'plus' OR label IN {'Add', '加入'}")).firstMatch).tap()
            for (name, text) in zip(fields, texts) {
                try see(field(name)).tap()
                field(name).typeText(text)
            }
            try checkPage("\(page)-2-add")
            app.buttons["確認新增"].tap()
            try see(field("搜尋")).tap()
            field("搜尋").typeText(texts[0])
            try checkList("\(page)-3-new", texts[1])
            app.staticTexts[texts[1]].firstMatch.tap()
            _ = try see(app.buttons["儲存"].firstMatch)
            try checkPage("\(page)-4-edit")
            field(fields[1]).tap()
            field(fields[1]).typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: texts[1].count) + texts[2])
            app.buttons["儲存"].firstMatch.tap()
            try checkList("\(page)-5-changed", texts[2])
            if app.staticTexts[texts[1]].exists { wrong.append("\(page): the old row is still there") }
        }
        XCTAssertEqual(wrong, [])
    }

    /// The offer of a newer table and its tap, with the pictures. tables.sh gives a new installation, and the folders tables-old and tables-new for the downloads.
    func testAnOlderTableHasAnUpdate() throws {
        guard ProcessInfo.processInfo.environment["LIME7_FIRST_RUN"] == "tables" else { throw XCTSkip("only for tables.sh") }
        let folder = try deviceData() + "/tmp/first-run", app = XCUIApplication(bundleIdentifier: appID)
        let live = try container("Shared/AppGroup", id: "group.\(appID)") + "/lime.db"
        func see(_ element: XCUIElement, _ seconds: Double = 20) throws -> XCUIElement {
            guard element.waitForExistence(timeout: seconds) else { throw NSError(domain: "not there: \(element)\n\(app.debugDescription)", code: 1) }
            return element
        }
        func picture(_ name: String) throws {
            Thread.sleep(forTimeInterval: 1)
            try app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(folder)/tables-\(name).png"))
        }
        func launch(_ tables: String) throws {
            app.terminate()
            app.launchEnvironment["LIME_TABLE_FOLDER"] = "\(folder)/\(tables)"
            app.launch()
            try see(app.buttons["輸入法"].firstMatch).tap()
        }
        func openInstallPage() throws {
            let button = app.buttons["im_install_fab"]
            (button.waitForExistence(timeout: 3) ? button : try see(app.buttons["plus"].firstMatch)).tap()
            _ = try see(app.staticTexts["下載 / 匯入輸入法"].firstMatch)
        }
        func count(_ table: String) -> Int { (try? query("SELECT '', '', count(*) FROM \(table)", at: live).first?.score) ?? -1 }
        let sizes = ["cj": 119_087, "phonetic": 97_925], old = ["cj": 37_244, "phonetic": 94_945]

        try launch("tables-old")
        try openInstallPage()
        try picture("1-list")
        for (table, search) in [("phonetic", "Phonetic"), ("cj", "Cangjie")] {
            let field = try see(app.textFields["搜尋輸入法"].firstMatch)
            field.tap()
            if let text = field.value as? String, text != "搜尋輸入法" { field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: text.count)) }
            field.typeText(search)
            let button = app.buttons["install_variant_\(table)"]
            if !button.waitForExistence(timeout: 3) { try see(app.staticTexts[table == "cj" ? "倉頡" : "注音"].firstMatch).tap() }
            try see(button).tap()
            XCTAssertTrue(waitUntil(90) { count(table) == old[table] }, "\(table): \(count(table))")
        }
        try launch("tables-new")
        try openInstallPage()
        for table in ["phonetic", "cj"] { _ = try see(app.buttons["update_table_\(table)"].firstMatch) }
        XCTAssertTrue(app.staticTexts["有新版字根"].exists)
        XCTAssertTrue(app.staticTexts["新版沒有連打詞，改由智慧選字組詞"].exists)
        try picture("2-offer")
        app.buttons["update_table_phonetic"].firstMatch.tap()
        XCTAssertTrue(waitUntil(90) { count("phonetic") == sizes["phonetic"] }, "\(count("phonetic"))")
        XCTAssertTrue(waitUntil(30) { !app.buttons["update_table_phonetic"].exists })
        XCTAssertEqual(count("cj"), old["cj"], "without a tap nothing changes")
        try picture("3-after")

        // The same offer on the page of 倉頡
        try launch("tables-new")
        open("倉頡", in: app)
        _ = try see(app.buttons["update_table_cj"].firstMatch)
        try picture("4-page")
        app.buttons["update_table_cj"].firstMatch.tap()
        XCTAssertTrue(waitUntil(90) { count("cj") == sizes["cj"] }, "\(count("cj"))")
        XCTAssertTrue(waitUntil(30) { !app.buttons["update_table_cj"].exists })
        // iOS can join the number with its name.
        let number = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '119087' OR value CONTAINS '119087'")).firstMatch
        let isThere = number.waitForExistence(timeout: 20)
        try picture("5-page-after")
        XCTAssertTrue(isThere, "the number on the page")
    }

    /// Ten times, with the keyboard alive: the app gets 倉頡, the user picks 你, and the app restores the backup of restores.sh. Each restore replaces the
    /// database of the app and then the one of the keyboard. The script looks for "disk I/O error" in the log.
    func testTenRestoresWhileTheKeyboardIsAlive() throws {
        guard ProcessInfo.processInfo.environment["LIME7_FIRST_RUN"] == "restores" else { throw XCTSkip("only for restores.sh") }
        let folder = try deviceData() + "/tmp/first-run", live = try container("Shared/AppGroup", id: "group.\(appID)") + "/lime.db", keyboard = try databasePath()
        let uses = "SELECT context, word, userscore FROM ngram WHERE context='@#phonetic/su3' AND word='你'", rows = "SELECT '', '', count(*) FROM cj"
        let app = XCUIApplication(bundleIdentifier: appID)
        let start = try query(uses, at: folder + "/backup.db").first?.score ?? 0
        XCTAssertEqual(try query(rows, at: folder + "/backup.db").first?.score, 0)
        var log = ""
        func number(_ file: String) -> UInt64 { ((try? FileManager.default.attributesOfItem(atPath: file))?[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0 }
        func launch(_ arguments: [String]) {
            app.launchArguments = arguments
            app.launch()
        }
        /// In every second round the keyboard was open when the user went to the app.
        func type(_ word: String) {
            host.activate()
            if !waitUntil(3, isKeyboardVisible) { host.textFields["ldqp_field"].tap() }
            XCTAssertTrue(waitUntil(10, isKeyboardVisible), host.debugDescription)
            Thread.sleep(forTimeInterval: 1.5) // XCUITest sees the keys before they are on the screen again.
            // A new keyboard has the English keys until it has read the input methods.
            XCTAssertTrue(waitUntil(15) { self.items().contains { $0.isKey && self.name($0.label) == "3" } }, "no keys of 注音")
            keys = [:]
            self.type("su3")
            pick(word)
        }
        startSession()
        for round in 1...10 {
            let process = processes(Self.keyboardProgram).first
            launch(["-LimeUITestKeyboardTheme", "0", "-LimeUITestImportTables", "cj=倉頡=\(repository)/Database/cj.zip"])
            type("你")
            XCTAssertTrue(waitUntil(30) { (try? query(rows).first?.score) ?? 0 > 20_000 }, "round \(round): no 倉頡 in the keyboard")
            XCTAssertTrue(waitUntil(20) { (try? query(uses).first?.score) == start + 1 }, "round \(round): the pick is not counted once")
            if round % 2 == 0 { endInput() }

            let before = (number(live), number(keyboard)), begin = Date()
            launch(["-limeUITestRestoreFromDocuments", "backup.zip"])
            if round % 3 == 0 {
                XCTAssertTrue(app.staticTexts["restore_done"].waitForExistence(timeout: 60), app.debugDescription)
            } else { // The user is back in the other app just when the file is new.
                XCTAssertTrue(waitUntil(60) { number(live) != before.0 }, "round \(round): no restore")
            }
            let inApp = Date().timeIntervalSince(begin)
            host.activate()
            if !waitUntil(3, isKeyboardVisible) { host.textFields["ldqp_field"].tap() }
            XCTAssertTrue(waitUntil(30) { number(keyboard) != before.1 }, "round \(round): the keyboard keeps its old database")
            let inKeyboard = Date().timeIntervalSince(begin)
            XCTAssertTrue(waitUntil(20) { (try? query(rows).first?.score) == 0 && (try? query(uses).first?.score ?? 0) == start },
                          "round \(round): not the state of the backup")
            log += String(format: "round %d: the app replaced its file after %.1f s, the keyboard after %.1f s, keyboard process %@ -> %@\n", round, inApp, inKeyboard,
                          "\(process.map { "\($0)" } ?? "none")", "\(processes(Self.keyboardProgram).first.map { "\($0)" } ?? "none")")
            try log.write(toFile: folder + "/restores.txt", atomically: true, encoding: .utf8)
        }
        type("你")
        endInput()
        XCTAssertTrue(waitUntil(20) { (try? query(uses).first?.score) == start + 1 }, "a pick after the last restore")
    }

    /// 你好 with other input methods, after `testFirstRunOfLime7`. The best list comes from the same search as for 注音. The app gets the
    /// tables and the types, and then only the menu of the keyboard changes the input method, as for a user.
    func testOtherInputMethodsOfLime7() throws {
        guard ProcessInfo.processInfo.environment["LIME7_FIRST_RUN"] == "methods" else { throw XCTSkip("only for first_run.sh") }
        let folder = try deviceData() + "/tmp/first-run"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        var log = ""
        func check(_ name: String, _ input: String) throws {
            // The keyboard can still take the table from the app.
            let start = Date()
            for attempt in 1...20 {
                type(input)
                if candidates().contains("你好") || attempt == 20 { break }
                backspace(input.count)
            }
            log += String(format: "%@ %@: %@, %.1f s\n", name, input, "\(candidates().prefix(8))", Date().timeIntervalSince(start))
            try log.write(toFile: "\(folder)/methods.txt", atomically: true, encoding: .utf8)
            try host.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(folder)/methods-\(name).png"))
            XCTAssertEqual(candidates().first, "你好", name)
            let before = text().dropLast(input.count)
            pick("你好")
            XCTAssertEqual(text(), before + "你好", name)
        }
        for (name, input) in [("hsu_symbol", "nefhwf"), ("eten26_symbol", "nejhzj")] {
            try configure(type: name, setsLayout: true)
            startSession()
            // Without the round before it, the first start of the keyboard is still running.
            XCTAssertTrue(waitUntil(120) {
                (try? self.query("SELECT key, value, 0 FROM metadata WHERE key='lime_first_start' AND CAST(value AS INTEGER)>0").isEmpty) == false
            }, "the first start of the keyboard did not end")
            try check(name, input)
            endInput()
        }
        try configure(tables: [("cj", "倉頡"), ("array", "行列")], setsLayout: true)
        startSession()
        for (name, label, input) in [("cj", "倉頡輸入法", "onfvnd"), ("array", "行列輸入法", "kjcwgf"), ("phonetic", "注音輸入法", "su3cl3")] {
            // The keyboard takes the new tables a moment after its start.
            var item = host.buttons[label]
            for attempt in 1...6 {
                key("space.bar").press(forDuration: 1.2)
                item = host.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", label, "✓ " + label)).firstMatch
                if item.waitForExistence(timeout: 3) { break }
                XCTAssertLessThan(attempt, 6, "no \(label) in the menu:\n\(host.debugDescription)")
                host.buttons["取消"].tap()
                Thread.sleep(forTimeInterval: 2)
            }
            XCTAssertFalse(host.buttons["version"].exists, "a row that is no input method")
            if name == "cj" { try host.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(folder)/methods-menu.png")) }
            item.tap()
            Thread.sleep(forTimeInterval: 1)
            keys = [:]
            try check(name, input)
        }
        try editThePhrases(folder)
        endInput()
    }

    /// Holding the bar gives × and 記住新詞. No table has 你好天, so it has a × only after the first pick.
    private func editThePhrases(_ folder: String) throws {
        func picture(_ name: String) throws { try host.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(folder)/edit-\(name).png")) }
        func hold(_ item: Item?) throws {
            let first = try XCTUnwrap(item, host.debugDescription).frame
            host.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: first.midX, dy: first.midY)).press(forDuration: 1)
            XCTAssertTrue(host.buttons["完成"].waitForExistence(timeout: 5), host.debugDescription)
        }
        type("su3cl3wu0")
        pick("你好天")
        let before = text()
        Thread.sleep(forTimeInterval: 1) // Another thread writes the phrase into the database.
        type("su3cl3wu0")
        XCTAssertTrue(candidates().contains("你好天"), "\(candidates())")
        try hold(candidateItems().first)
        try picture("1-mode")
        let marked = host.buttons["移除你好天"].frame
        XCTAssertGreaterThanOrEqual(marked.minX, host.frame.minX)
        XCTAssertLessThanOrEqual(marked.maxX, host.frame.maxX, "the user sees the phrase and its ×")
        let tool = host.buttons["＋ 記住新詞"].frame
        XCTAssertTrue(marked.maxY <= tool.minY + 1 || marked.maxX <= tool.minX, "no button over the phrase")
        host.buttons["移除你好天"].tap()
        XCTAssertTrue(waitUntil(5) { !self.host.buttons["移除你好天"].exists }, host.debugDescription)
        try picture("2-removed")
        host.buttons["完成"].tap()
        XCTAssertFalse(candidates().contains("你好天"), "\(candidates())")
        // In the long input, 你好 comes after several phrases and can be outside of the bar.
        backspace(9)
        for (keys, word) in [("su3cl3", "你好"), ("wu0", "天")] { type(keys); pick(word) }
        XCTAssertEqual(text(), before + "你好天")
        try hold(candidateItems().first)
        host.buttons["＋ 記住新詞"].tap()
        let save = host.buttons["記住"]
        XCTAssertTrue(save.waitForExistence(timeout: 5), host.debugDescription)
        try picture("3-editor")
        host.buttons["減少一字"].tap() // four characters at the start: 天你好天
        save.tap()
        XCTAssertTrue(waitUntil(5) { !save.exists })
        type("su3cl3wu0")
        try picture("4-remembered")
        XCTAssertEqual(candidates().first, "你好天")
        pick("你好天")

        // The same in the expanded list. It covers the keys, so `candidateItems` finds nothing there.
        type("su3cl3wu0")
        host.buttons["lime_candidates_more"].tap()
        XCTAssertTrue(host.buttons["lime_candidates_less"].waitForExistence(timeout: 5), host.debugDescription)
        try hold(items().first { $0.label == "你好天" && !$0.isKey })
        try picture("5-expanded")
        host.buttons["完成"].tap()
        XCTAssertTrue(waitUntil(5) { !self.host.buttons["完成"].exists })
        XCTAssertTrue(host.buttons["lime_candidates_less"].exists, "the list stays open")
        host.buttons["lime_candidates_less"].tap()
        backspace(9)
    }

    // MARK: Keyboard

    private func open(_ label: String, in settings: XCUIApplication) {
        let named = NSPredicate(format: "label BEGINSWITH %@", label)
        // Some pages name the row itself, others only its content.
        func row() -> XCUIElement? {
            // `isHittable` fails the test if iOS gives no point for a row, for example under a bar.
            let page = settings.frame.insetBy(dx: 0, dy: 110)
            return [settings.cells.matching(named), settings.cells.containing(named)].map(\.firstMatch)
                .first { $0.exists && page.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
        }
        for _ in 0..<8 where !waitUntil(3, { row() != nil }) { settings.swipeUp() }
        guard let found = row() else {
            return XCTFail("no \(label) in Settings:\n\(settings.debugDescription)")
        }
        found.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5)).tap()
        Thread.sleep(forTimeInterval: 1)
    }

    private func switchFullAccessOff() throws {
        let unfinished = try deviceData() + "/tmp/ldqp-settings-unfinished"
        XCTAssertTrue(FileManager.default.createFile(atPath: unfinished, contents: nil), "cannot write \(unfinished)")
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        for label in ["General", "Keyboard", "Keyboards", appName] { open(label, in: settings) }
        let access = settings.switches.firstMatch
        XCTAssertTrue(access.waitForExistence(timeout: 10), settings.debugDescription)
        if access.value as? String != "0" { access.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap() }
        XCTAssertTrue(waitUntil(10) { access.value as? String == "0" }, settings.debugDescription)
        settings.terminate()
    }

    /// Switches LIME and Full Access on in Settings, like a user.
    private func enableKeyboardOnNewDevice() throws {
        let global = try deviceData() + "/Library/Preferences/.GlobalPreferences.plist"
        func isEnabled() -> Bool {
            (NSDictionary(contentsOfFile: global)?["AppleKeyboards"] as? [String])?.contains("\(appID).keyboard") == true
        }
        // If XCUITest loses Settings on the way, LIME can be in the list without Full Access. The next test then goes on here.
        let unfinished = try deviceData() + "/tmp/ldqp-settings-unfinished"
        let isUnfinished = FileManager.default.fileExists(atPath: unfinished)
        if isEnabled(), !isUnfinished { return }
        XCTAssertTrue(FileManager.default.createFile(atPath: unfinished, contents: nil), "cannot write \(unfinished)")
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        for label in ["General", "Keyboard", "Keyboards"] { open(label, in: settings) }
        if !isUnfinished || !settings.cells["\(appID).keyboard"].waitForExistence(timeout: 5) {
            for label in ["Add New Keyboard", appName] { open(label, in: settings) }
        }
        // The list shows the new keyboard at once. iOS writes the preference file later.
        XCTAssertTrue(settings.cells["\(appID).keyboard"].waitForExistence(timeout: 20),
                      "LIME was not added:\n\(settings.debugDescription)")
        open(appName, in: settings)
        let access = settings.switches.firstMatch
        XCTAssertTrue(access.waitForExistence(timeout: 10), settings.debugDescription)
        if access.value as? String != "1" {
            access.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
            let allow = settings.alerts.buttons["Allow"]
            XCTAssertTrue(allow.waitForExistence(timeout: 10), settings.debugDescription)
            allow.tap()
        }
        XCTAssertTrue(waitUntil(10) { access.value as? String == "1" }, settings.debugDescription)
        XCTAssertTrue(waitUntil(60, isEnabled), "LIME is not in the stored keyboard list")
        try FileManager.default.removeItem(atPath: unfinished)
        settings.terminate()
    }

    private func configure(type: String = "standard", smart: Bool = true, dictionary: String? = nil,
                           tables: [(name: String, label: String)] = [], setsLayout: Bool = false) throws {
        let app = XCUIApplication(bundleIdentifier: appID)
        app.launchArguments = ["-LimeUITestKeyboardTheme", "0", "-LimeUITestKeyboardList", "phonetic",
                               "-LimeUITestPhoneticType", type, "-LimeUITestSmartChinese", smart ? "1" : "0"]
        if setsLayout { app.launchArguments += ["-LimeUITestPhoneticLayout", "1"] }
        if !tables.isEmpty {
            let list = tables.map { "\($0.name)=\($0.label)=\(repository)/Database/\($0.name).zip" }.joined(separator: ";")
            app.launchArguments += ["-LimeUITestImportTables", list]
        }
        if try dictionary != nil || !hasImportedTable() {
            app.launchArguments += ["-LimeUITestImportPhonetic", repository + "/Database/" + (dictionary ?? "phonetic.zip")]
        }
        app.launch()
        // The keyboard reads this file through cfprefsd. Require the stored values.
        let plist = try container("Shared/AppGroup", id: "group.\(appID)")
            + "/Library/Preferences/group.\(appID).plist"
        XCTAssertTrue(waitUntil(20) {
            let stored = NSDictionary(contentsOfFile: plist)
            return stored?["phonetic_keyboard_type"] as? String == type && stored?["active_im"] as? String == "phonetic"
                && stored?["smart_chinese_input"] as? Bool == smart
        }, "preferences were not stored: \(String(describing: NSDictionary(contentsOfFile: plist)))")
        // XCUITest gave up ending a busy app after its first import on a new device.
        end("/LimeIME.app/LimeIME")
    }

    /// Starts a new client and a new keyboard process, so no memory cache can supply a result.
    /// Returns only when LIME alone is visible. Until then nothing has been typed, so the keyboard can be opened again.
    private func startSession() {
        var doubled = false
        for attempt in 1...4 {
            if attempt == 3 {
                let other = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
                other.launch()
                other.terminate()
            }
            if attempt == 2, !doubled {
                host.buttons["ldqp_end"].tap()
                Thread.sleep(forTimeInterval: 1)
            } else {
                host.terminate()
                // A keyboard that started too slowly has no input yet. It stays, so that it is ready in time now.
                if !doubled { killKeyboard() }
                host.launch()
            }
            let field = host.textFields["ldqp_field"]
            XCTAssertTrue(field.waitForExistence(timeout: 20))
            // A simulator with a hardware keyboard hides the software keyboard until a touch.
            if !waitUntil(2, isKeyboardVisible) { field.tap() }
            guard waitUntil(8, isKeyboardVisible) else {
                // On iOS 27 LIME is sometimes drawn while XCUITest does not see its keys.
                doubled = false
                note("no keyboard elements, attempt \(attempt)")
                XCTAssertLessThan(attempt, 4, "no keyboard elements:\n\(host.debugDescription)")
                continue
            }
            selectLIME()
            doubled = isAppleKeyboardUnderLIME()
            if !doubled { break }
            note("Apple's keyboard stays under LIME, attempt \(attempt)")
            XCTAssertLessThan(attempt, 4, "Apple's keyboard stays under LIME:\n\(host.debugDescription)")
        }
        XCTAssertTrue(key("s").exists, "LIME phonetic keyboard is not visible:\n\(host.debugDescription)")
        // Wait for the first appearance to finish loading its table.
        Thread.sleep(forTimeInterval: 1.5)
        keyboardProcess = processes(Self.keyboardProgram).first
        XCTAssertNotNil(keyboardProcess, "LIME has no process")
    }

    private func selectLIME() {
        keys = [:]
        for _ in 0..<4 {
            // A new device covers its first keyboard with a tip.
            let tip = host.buttons["Continue"]
            if tip.exists { tip.tap() }
            if key("s").waitForExistence(timeout: 3), key("a").exists { break }
            let globe = host.buttons.matching(NSPredicate(
                format: "label ==[c] 'Next keyboard' OR label == 'Emoji'")).firstMatch
            if globe.exists { globe.tap() }
        }
    }

    /// iOS 27 draws a keyboard of its own while LIME starts. If LIME needs more than about five seconds, that keyboard
    /// can stay under the keys of LIME. Both have a key "s", so a touch would go to the wrong place.
    private func isAppleKeyboardUnderLIME() -> Bool {
        host.otherElements["UIKeyboardLayoutStar Preview"].exists
    }

    /// The next input in the same keyboard process, with every cache as the last input left it.
    private func openField() {
        for attempt in 1...3 {
            host.textFields["ldqp_field"].tap()
            let visible = waitUntil(8, isKeyboardVisible)
            XCTAssertTrue(processes(Self.keyboardProgram).contains { $0 == keyboardProcess },
                          "the keyboard process ended by itself:\n\(host.debugDescription)")
            if !visible {
                // On iOS 27 LIME is sometimes drawn while XCUITest does not see its keys. Longer waits do not help.
                XCTAssertTrue(host.screenshot().image.cgImage.map(Self.showsKeys) == true, "no keyboard:\n\(host.debugDescription)")
                note("LIME is drawn, but it has no keyboard elements in the open field, attempt \(attempt)")
                XCTAssertLessThan(attempt, 3, "no keyboard elements:\n\(host.debugDescription)")
                host.buttons["ldqp_end"].tap()
                Thread.sleep(forTimeInterval: 1)
                continue
            }
            Thread.sleep(forTimeInterval: 1)
            keys = [:]
            if !isAppleKeyboardUnderLIME() { return }
            note("Apple's keyboard stays under LIME in the open field, attempt \(attempt)")
            XCTAssertLessThan(attempt, 3, "Apple's keyboard stays under LIME:\n\(host.debugDescription)")
            endInput()
        }
    }

    /// The gate prints these lines in its own log.
    private func note(_ text: String) {
        XCTContext.runActivity(named: "LDQP note: \(text)") { _ in record(text) }
    }

    /// Scrolls the strip like a user until the word is visible. The first scroll loads the full list.
    private func reveal(_ word: String) {
        for _ in 0..<40 {
            let shown = candidateItems()
            if shown.contains(where: { $0.label == word && $0.frame.minX > 45 && $0.frame.maxX < host.frame.maxX - 45 }) { return }
            guard let y = shown.first?.frame.midY else { break }
            let origin = host.coordinate(withNormalizedOffset: .zero)
            origin.withOffset(CGVector(dx: host.frame.maxX - 70, dy: y))
                .press(forDuration: 0.02, thenDragTo: origin.withOffset(CGVector(dx: host.frame.midX, dy: y)))
            // The strip runs on after the finger is gone.
            var last = candidateItems().map(\.frame)
            _ = waitUntil(4) {
                Thread.sleep(forTimeInterval: 0.2)
                let now = self.candidateItems().map(\.frame)
                defer { last = now }
                return now == last
            }
        }
        record("missing \(word)")
        XCTFail("\(word) cannot be reached: \(candidates())")
    }

    private func isKeyboardVisible() -> Bool {
        // The first key of the system keyboard or of LIME.
        // One snapshot, because the key can go away between two questions while the keyboard closes.
        guard host.keys.firstMatch.exists, let first = try? host.keys.firstMatch.snapshot() else { return false }
        return first.frame.minY < host.frame.maxY
    }

    /// The four rows of keys have dark letters on light keys. An empty keyboard or no keyboard has none there.
    nonisolated static func showsKeys(_ screen: CGImage) -> Bool {
        let width = 200, height = 400
        var pixels = [UInt8](repeating: 255, count: width * height)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
        context.draw(screen, in: CGRect(x: 0, y: 0, width: width, height: height))
        return stride(from: 0.64, to: 0.84, by: 0.05).allSatisfy { top in
            let row = pixels[(Int(top * 400) * width)..<(Int((top + 0.05) * 400) * width)]
            let dark = row.filter { $0 < 130 }.count
            return dark > row.count / 100 && dark < row.count / 3
        }
    }

    /// A label can continue with a second one, such as "123 EN".
    private func key(_ name: String) -> XCUIElement {
        return host.keys.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@ OR label BEGINSWITH %@",
                                              name, name + " ", name + "\\t")).firstMatch
    }

    /// The first part of a label such as `s ㄋ`, or of `s\t˙ ㄙ` with two signs of 許氏
    private func name(_ label: String) -> String { label.components(separatedBy: " ")[0].components(separatedBy: "\\t")[0] }

    private func type(_ input: String) {
        if keys.isEmpty {
            keyboardOrigin = .zero
            guard let local = items().first(where: { $0.isKey && name($0.label) == "s" }) else {
                return XCTFail("no key s:\n\(host.debugDescription)")
            }
            let screen = key("s").frame
            keyboardOrigin = CGPoint(x: screen.minX - local.frame.minX, y: screen.minY - local.frame.minY)
            for item in items() where item.isKey && !item.label.isEmpty {
                let name = name(item.label)
                if name == "space.bar" { keys[" "] = item.frame }
                if name.count == 1, keys[name.first!] == nil { keys[name.first!] = item.frame }
            }
        }
        for character in input {
            guard let frame = keys[character] else { return XCTFail("no key \(character) in \(keys.keys.sorted())") }
            let before = text()
            tap(frame)
            XCTAssertTrue(waitUntil(5) { self.text() == before + String(character) },
                          "key \(character) after \(before) gave \(text())")
        }
        Thread.sleep(forTimeInterval: 0.6)
    }

    private func backspace(_ count: Int) {
        let delete = host.keys.matching(NSPredicate(format: "label BEGINSWITH 'delete'")).firstMatch
        XCTAssertTrue(delete.exists)
        for _ in 0..<count {
            let before = text()
            delete.tap()
            XCTAssertTrue(waitUntil(5) { self.text() == String(before.dropLast()) },
                          "Backspace after \(before) gave \(text())")
        }
        Thread.sleep(forTimeInterval: 0.6)
    }

    private struct Item { let label: String, frame: CGRect, isKey: Bool }

    /// One atomic snapshot of every visible key and button, in screen order.
    private func items() -> [Item] {
        guard let root = try? host.snapshot() else { return [] }
        var found: [Item] = []
        func visit(_ element: XCUIElementSnapshot) {
            if element.elementType == .key || element.elementType == .button {
                found.append(Item(label: element.label,
                                  frame: element.frame.offsetBy(dx: keyboardOrigin.x, dy: keyboardOrigin.y),
                                  isKey: element.elementType == .key))
            }
            element.children.forEach(visit)
        }
        visit(root)
        return found.sorted { $0.frame.minX < $1.frame.minX }
    }

    /// Visible candidates in screen order, without the typed code.
    private func candidateItems() -> [Item] {
        let all = items()
        guard let top = all.filter(\.isKey).map(\.frame.minY).min() else { return [] }
        let right = host.frame.maxX  // Read once: each read asks the app again and needs about 0.14 s.
        return all.filter {
            !$0.isKey && $0.frame.midY < top && $0.frame.midY > top - 70 && $0.frame.minX < right
                && $0.label.unicodeScalars.contains { $0.value > 0x3000 && $0.value < 0x1F000 }
        }
    }

    private func expectFirst(_ word: String, _ message: String, line: UInt = #line) {
        var shown = candidates()
        _ = waitUntil(5) { shown = candidates(); return shown.first == word }
        XCTAssertEqual(shown.first, word, "\(message): \(shown)", line: line)
    }

    private func candidates() -> [String] { candidateItems().map(\.label) }

    private func tap(_ frame: CGRect) {
        host.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
    }

    private func pick(_ word: String) {
        let typed = text()
        // A slow machine can need longer for the search after the last pick. A list that stays old still fails.
        var shown = candidateItems()
        if !shown.contains(where: { $0.label == word }) {
            _ = waitUntil(5) { shown = candidateItems(); return shown.contains { $0.label == word } }
        }
        guard let item = shown.first(where: { $0.label == word }) else {
            return XCTFail("\(word) is not offered: \(shown.map(\.label))")
        }
        record("before \(word)")
        tap(item.frame)
        XCTAssertTrue(waitUntil(5) {
            self.text() != typed && self.text().contains(word)
        }, "pick \(word) gave \(text())")
        Thread.sleep(forTimeInterval: 0.6)
        record("picked \(word)")
    }

    private func record(_ name: String) {
        let shot = XCTAttachment(screenshot: host.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func text() -> String { host.textFields["ldqp_field"].value as? String ?? "" }

    private func endInput() {
        host.buttons["ldqp_end"].tap()
        XCTAssertTrue(waitUntil(5) { !self.isKeyboardVisible() }, "the keyboard is still visible")
    }

    private func waitUntil(_ seconds: TimeInterval, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.1)
        } while Date() < end
        return false
    }

    // MARK: Device files. A simulator process can read its device directory.

    private var repository: String {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().path
    }

    private func deviceData() throws -> String {
        let home = NSHomeDirectory()
        guard let range = home.range(of: "/Containers/") else {
            throw XCTSkip("unsupported device layout: \(home)") // The gate rejects every skip.
        }
        return String(home[..<range.lowerBound])
    }

    private func container(_ kind: String, id: String) throws -> String {
        let root = try deviceData() + "/Containers/" + kind
        for name in try FileManager.default.contentsOfDirectory(atPath: root) {
            let path = "\(root)/\(name)"
            let metadata = NSDictionary(contentsOfFile: path + "/.com.apple.mobile_container_manager.metadata.plist")
            if metadata?["MCMMetadataIdentifier"] as? String == id { return path }
        }
        throw NSError(domain: "LDQP", code: 1, userInfo: [NSLocalizedDescriptionKey: "no container for \(id)"])
    }

    private func databasePath() throws -> String {
        try container("Data/PluginKitPlugin", id: "\(appID).keyboard")
            + "/Library/Application Support/LimeIME/lime.db"
    }

    private func hasImportedTable() throws -> Bool {
        guard let path = try? databasePath(), FileManager.default.fileExists(atPath: path) else { return false }
        // A test that ended early can leave the layout that it picked. A new import brings the usual one back.
        return (try? query("SELECT code, word, 0 FROM phonetic LIMIT 1").isEmpty) == false
            && (try? query("SELECT keyboard, '', 0 FROM im WHERE code = 'phonetic' AND title = 'keyboard'").first?.code) == "phonetic"
    }

    private func sql<T>(at path: String? = nil, _ body: (OpaquePointer) throws -> T) throws -> T {
        var db: OpaquePointer?
        guard sqlite3_open_v2(try path ?? databasePath(), &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let db else {
            throw NSError(domain: "LDQP", code: 2, userInfo: [NSLocalizedDescriptionKey: "cannot open the database"])
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 5000)
        return try body(db)
    }

    private func execute(_ statement: String) throws {
        try sql { db in
            guard sqlite3_exec(db, statement, nil, nil, nil) == SQLITE_OK else {
                throw NSError(domain: "LDQP", code: 3, userInfo: [
                    NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db)) + ": " + statement])
            }
        }
    }

    private func query(_ statement: String, at path: String? = nil) throws -> [Row] {
        try sql(at: path) { db in
            var handle: OpaquePointer?
            guard sqlite3_prepare_v2(db, statement, -1, &handle, nil) == SQLITE_OK else {
                throw NSError(domain: "LDQP", code: 4, userInfo: [
                    NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
            }
            defer { sqlite3_finalize(handle) }
            var rows: [Row] = []
            while sqlite3_step(handle) == SQLITE_ROW {
                rows.append(Row(sqlite3_column_text(handle, 0).map { String(cString: $0) } ?? "",
                                sqlite3_column_text(handle, 1).map { String(cString: $0) } ?? "",
                                Int(sqlite3_column_int(handle, 2))))
            }
            return rows
        }
    }

    private func reset(only words: [String]? = nil, learned: [Row] = []) throws {
        let dictionary = Self.dictionary.filter { words?.contains($0.word) ?? true }
        if try !hasImportedTable() {
            // First run on this device: one appearance copies the installed table to the keyboard.
            startSession()
            XCTAssertTrue(waitUntil(60) { (try? self.hasImportedTable()) == true })
        }
        host.terminate()
        killKeyboard()
        var statement = "BEGIN; DELETE FROM phonetic; DELETE FROM related;"
        // LIME creates this table with its first journal entry.
        if try !query("SELECT name, name, 0 FROM sqlite_master WHERE name='learn_outbox'").isEmpty {
            statement += "DELETE FROM learn_outbox;"
        }
        for row in dictionary {
            let plain = String(row.code.enumerated().filter { $0.offset == 0 || !"3467 ".contains($0.element) }.map(\.element))
            statement += "INSERT INTO phonetic(code,code3r,word,score,basescore) VALUES('\(row.code)','\(plain)','\(row.word)',0,\(row.base));"
        }
        for row in learned {
            statement += "INSERT INTO phonetic(code,code3r,word,score,basescore) VALUES('\(row.code)','\(row.code)','\(row.word)',\(row.score),0);"
        }
        try execute(statement + "COMMIT;")
        XCTAssertEqual(try query("SELECT code, word, score FROM phonetic").count, dictionary.count + learned.count)
    }

    /// The import of the app and the sync of the keyboard, like the download in Settings.
    private func importDictionary(_ name: String = "phoneticcomplete.zip", rows: Int = 90000, smart: Bool = false) throws {
        func count() -> Int { (try? query("SELECT '', '', count(*) FROM phonetic"))?.first?.score ?? 0 }
        host.terminate()
        killKeyboard()
        // Without its revision too, or the keyboard can skip the import: the unit tests make a new database for the app,
        // and that one counts from the start again.
        if let meta = try? query("SELECT name, name, 0 FROM sqlite_master WHERE name = 'sync_meta'"), !meta.isEmpty {
            try execute("DELETE FROM phonetic; DELETE FROM related;"
                + "DELETE FROM sync_meta WHERE key IN ('rev:phonetic', 'applied_generation');")
        }
        try configure(smart: smart, dictionary: name)
        startSession()
        XCTAssertTrue(waitUntil(90) { count() > rows }, "the keyboard has \(count()) rows: \(syncState())")
        // The related table and this mark come after the table. Without the mark the next start copies them again.
        XCTAssertTrue(waitUntil(20) {
            (try? query("SELECT key, value, 0 FROM sync_meta WHERE key = 'applied_generation'").isEmpty) == false
        }, "the import did not end")
        host.terminate()
        killKeyboard()
        try execute("UPDATE phonetic SET score = 0 WHERE score <> 0; DELETE FROM related;")
    }

    /// What the app published, what the keyboard took over, and the last error of the keyboard.
    private func syncState() -> String {
        let marks = "SELECT key, value, 0 FROM sync_meta WHERE key LIKE 'rev:%' OR key LIKE '%generation'"
            + " UNION ALL SELECT 'intent ' || tbl || ' ' || action, revision, 0 FROM im_lifecycle_intent"
            + " UNION ALL SELECT 'fence ' || tbl || ' ' || action, revision, 0 FROM editor_table_fence"
        let published = (try? container("Shared/AppGroup", id: "group.\(appID)")).map { $0 + "/lime.db" } ?? ""
        let app = Result { try query(marks + " UNION ALL SELECT 'rows', count(*), 0 FROM phonetic", at: published) }
        let keyboard = Result { try query("SELECT key, value, 0 FROM sync_meta") }
        let preferences = (try? container("Data/PluginKitPlugin", id: "\(appID).keyboard"))
            .flatMap { NSDictionary(contentsOfFile: $0 + "/Library/Preferences/\(appID).keyboard.plist") }
        return "app \(app), keyboard \(keyboard), error \(preferences?["keyboard_db_last_error"] ?? "none")"
    }

    /// The dictionary has these phrases already, so only a score shows what was learned.
    private func expectScored(_ expected: [Row], line: UInt = #line) throws {
        func rows() throws -> [Row] {
            try query("SELECT code, word, score FROM phonetic WHERE score > 0 AND length(word) > 1 ORDER BY code, word")
        }
        _ = waitUntil(8) { (try? rows()) == expected }
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(try rows(), expected, line: line)
    }

    /// Every row that is not in the dictionary. Waits for the writer, then requires stability.
    private func expectLearned(_ expected: [Row], line: UInt = #line) throws {
        let known = Self.dictionary.map { "(code='\($0.code)' AND word='\($0.word)')" }.joined(separator: " OR ")
        let statement = "SELECT code, word, score FROM phonetic WHERE NOT (\(known)) ORDER BY code, word"
        // Runtime learning also records its first character with standard keys.
        func rows() throws -> [Row] { try query(statement).filter { $0.word.count > 1 } }
        _ = waitUntil(8) { (try? rows()) == expected }
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(try rows(), expected, line: line)
        let evidence = XCTAttachment(string: "\(try query(statement))")
        evidence.name = "saved rows"
        evidence.lifetime = .keepAlways
        add(evidence)
    }

    private func score(_ code: String, _ word: String) throws -> Int? {
        try query("SELECT code, word, score FROM phonetic WHERE code='\(code)' AND word='\(word)'").first?.score
    }

    private func waitForScore(_ code: String, _ word: String, _ expected: Int) throws {
        let reached = waitUntil(8) { (try? self.score(code, word)) == expected }
        let found = try score(code, word)
        XCTAssertTrue(reached, "\(code)/\(word) has score \(String(describing: found))")
    }

    private static let keyboardProgram = "/LimeKeyboard.appex/LimeKeyboard"

    private func killKeyboard() { end(Self.keyboardProgram) }

    private func end(_ program: String) {
        processes(program).forEach { kill($0, SIGKILL) }
        XCTAssertTrue(waitUntil(30) { processes(program).isEmpty }, "\(program) is still running")
    }

    private func processes(_ program: String, in bundle: String) -> Bool {
        processes(program).contains { path(of: $0)?.contains((bundle as NSString).lastPathComponent) == true }
    }

    private func path(of process: Int32) -> String? {
        typealias PidPath = @convention(c) (Int32, UnsafeMutableRawPointer?, UInt32) -> Int32
        guard let function = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "proc_pidpath") else { return nil }
        var buffer = [CChar](repeating: 0, count: 4096)
        return unsafeBitCast(function, to: PidPath.self)(process, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : nil
    }

    /// The running processes of a program on this simulator.
    private func processes(_ program: String) -> [Int32] {
        typealias ListPids = @convention(c) (UnsafeMutableRawPointer?, Int32) -> Int32
        typealias PidPath = @convention(c) (Int32, UnsafeMutableRawPointer?, UInt32) -> Int32
        guard let list = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "proc_listallpids"),
              let path = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "proc_pidpath") else {
            XCTFail("cannot list processes")
            return []
        }
        let listPids = unsafeBitCast(list, to: ListPids.self)
        let pidPath = unsafeBitCast(path, to: PidPath.self)
        let device = String(NSHomeDirectory().components(separatedBy: "/data/Containers/")[0])
        var pids = [Int32](repeating: 0, count: 8192)
        let count = Int(listPids(&pids, Int32(pids.count * MemoryLayout<Int32>.size)))
        return pids.prefix(max(0, count)).filter { pid in
            var buffer = [CChar](repeating: 0, count: 4096)
            guard pidPath(pid, &buffer, UInt32(buffer.count)) > 0 else { return false }
            let executable = String(cString: buffer)
            return executable.contains(device) && executable.hasSuffix(program)
        }
    }
}

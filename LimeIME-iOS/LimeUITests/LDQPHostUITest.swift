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

    /// Bugs 8 and 14, with the agreed exception: dual layouts have no LD, so a pick takes the buffer.
    func testHsuReadsTonesAndHasNoLD() throws { try dualLayout("hsu", input: "nefhwf") }
    func testEten26ReadsTonesAndHasNoLD() throws { try dualLayout("eten26", input: "nejhzj") }

    private func dualLayout(_ type: String, input: String) throws {
        try configure(type: type)
        try reset()
        startSession()
        self.type(input)
        XCTAssertEqual(candidates().first, "你好", "\(candidates())")
        pick("你")
        XCTAssertEqual(text(), "你", "a dual layout pick consumes the full buffer")
        self.type(input)
        pick("你好")
        XCTAssertEqual(text(), "你你好")
        endInput()
        try expectLearned([Row("sucl", "你好", 1)])
        if type == "hsu" {
            startSession()
            self.type("xmf")
            XCTAssertEqual(candidates().first, "晚")
        }
    }

    /// #421: on a dual layout the first Space shows the characters of the first tone and the second one takes
    /// the marked candidate. With the table that the app downloads today.
    func testDualLayoutFirstToneSpaceOnScreen() throws {
        try importDictionary("phonetic.limedb")
        for (layout, inputs) in [("hsu", [("bm", "班"), ("jn", "真"), ("jew", "交")]), ("eten26", [("bm", "班")])] {
            try configure(type: layout)
            for (input, word) in inputs {
                startSession()
                type(input)
                let space = try XCTUnwrap(keys[" "])
                tap(space)
                XCTAssertTrue(waitUntil(5) { self.candidates().prefix(10).contains(word) },
                              "\(layout) \(input): \(candidates())")
                XCTAssertEqual(text(), input + " ", "the first Space commits nothing")
                record("\(layout) \(input) and a space")
                let marked = try XCTUnwrap(candidates().first)
                tap(space)
                XCTAssertTrue(waitUntil(5) { self.text() == marked }, "\(layout) \(input) gave \(text())")
                endInput()
            }
        }
    }

    /// The page of the layouts must not change how 許氏 is read, and the page of 注音 must not take the picked layout back.
    func testHsuWithAnotherLayoutIsStillReadAsHsu() throws {
        try configure(type: "hsu_symbol")
        let settings = XCUIApplication(bundleIdentifier: "org.limeime")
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
            for (input, word) in [("wk4fm ", "特區"), ("u.6j ", "由於"), ("w9 vu84", "台下"), ("rup su06", "今年"),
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

    // MARK: Keyboard

    /// Switches LIME and Full Access on in Settings, like a user.
    private func enableKeyboardOnNewDevice() throws {
        let global = try deviceData() + "/Library/Preferences/.GlobalPreferences.plist"
        func isEnabled() -> Bool {
            (NSDictionary(contentsOfFile: global)?["AppleKeyboards"] as? [String])?.contains("org.limeime.keyboard") == true
        }
        // If XCUITest loses Settings on the way, LIME can be in the list without Full Access. The next test then goes on here.
        let unfinished = try deviceData() + "/tmp/ldqp-settings-unfinished"
        let isUnfinished = FileManager.default.fileExists(atPath: unfinished)
        if isEnabled(), !isUnfinished { return }
        XCTAssertTrue(FileManager.default.createFile(atPath: unfinished, contents: nil), "cannot write \(unfinished)")
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        func open(_ label: String) {
            let named = NSPredicate(format: "label BEGINSWITH %@", label)
            // Some pages name the row itself, others only its content.
            func row() -> XCUIElement? {
                [settings.cells.matching(named), settings.cells.containing(named)].map(\.firstMatch)
                    .first { $0.exists && $0.isHittable }
            }
            for _ in 0..<8 where !waitUntil(3, { row() != nil }) { settings.swipeUp() }
            guard let found = row() else {
                return XCTFail("no \(label) in Settings:\n\(settings.debugDescription)")
            }
            found.tap()
            Thread.sleep(forTimeInterval: 1)
        }
        ["General", "Keyboard", "Keyboards"].forEach(open)
        if !isUnfinished || !settings.cells["org.limeime.keyboard"].waitForExistence(timeout: 5) {
            ["Add New Keyboard", "萊姆輸入法"].forEach(open)
        }
        // The list shows the new keyboard at once. iOS writes the preference file later.
        XCTAssertTrue(settings.cells["org.limeime.keyboard"].waitForExistence(timeout: 20),
                      "LIME was not added:\n\(settings.debugDescription)")
        open("萊姆輸入法")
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

    private func configure(type: String = "standard", smart: Bool = true, dictionary: String? = nil) throws {
        let app = XCUIApplication(bundleIdentifier: "org.limeime")
        app.launchArguments = ["-LimeUITestKeyboardTheme", "0", "-LimeUITestKeyboardList", "phonetic",
                               "-LimeUITestPhoneticType", type, "-LimeUITestSmartChinese", smart ? "1" : "0"]
        if try dictionary != nil || !hasImportedTable() {
            app.launchArguments += ["-LimeUITestImportPhonetic", repository + "/Database/" + (dictionary ?? "phonetic.zip")]
        }
        app.launch()
        // The keyboard reads this file through cfprefsd. Require the stored values.
        let plist = try container("Shared/AppGroup", id: "group.org.limeime")
            + "/Library/Preferences/group.org.limeime.plist"
        XCTAssertTrue(waitUntil(20) {
            let stored = NSDictionary(contentsOfFile: plist)
            return stored?["phonetic_keyboard_type"] as? String == type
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
        return host.keys.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@",
                                              name, name + " ")).firstMatch
    }

    private func type(_ input: String) {
        if keys.isEmpty {
            keyboardOrigin = .zero
            guard let local = items().first(where: { $0.isKey && ($0.label == "s" || $0.label.hasPrefix("s ")) }) else {
                return XCTFail("no key s:\n\(host.debugDescription)")
            }
            let screen = key("s").frame
            keyboardOrigin = CGPoint(x: screen.minX - local.frame.minX, y: screen.minY - local.frame.minY)
            for item in items() where item.isKey && !item.label.isEmpty {
                let name = item.label.split(separator: " ")[0]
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
        try container("Data/PluginKitPlugin", id: "org.limeime.keyboard")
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
        let published = (try? container("Shared/AppGroup", id: "group.org.limeime")).map { $0 + "/cold.limedb" } ?? ""
        let app = Result { try query(marks + " UNION ALL SELECT 'rows', count(*), 0 FROM phonetic", at: published) }
        let keyboard = Result { try query("SELECT key, value, 0 FROM sync_meta") }
        let preferences = (try? container("Data/PluginKitPlugin", id: "org.limeime.keyboard"))
            .flatMap { NSDictionary(contentsOfFile: $0 + "/Library/Preferences/org.limeime.keyboard.plist") }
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

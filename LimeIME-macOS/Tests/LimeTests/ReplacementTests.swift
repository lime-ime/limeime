import XCTest
import AppKit
import Carbon
import SQLite3
import LimeCoreC
@testable import LIME
@testable import LimeIME
@testable import LimeMacCore

/// Item 206, part 2: lime.db is replaced under the running input method.
final class ReplacementTests: Fixture {
    private var seed: URL!
    private var first: TestHost!
    private var second: TestHost!
    private var one: LimeInputController!
    private var two: LimeInputController!
    private var saved: [String: Any?] = [:]
    private let queue = DispatchQueue(label: "org.limeime.tests.replacement")
    private let reached = DispatchSemaphore(value: 0)
    private let gate = DispatchSemaphore(value: 0)
    private let secureInput = LimeInputController.secureInput

    private let codes: [Character: Int] = ["s": kVK_ANSI_S, "u": kVK_ANSI_U, "3": kVK_ANSI_3, "c": kVK_ANSI_C,
                                           "l": kVK_ANSI_L, "\r": kVK_Return]

    override func setUpWithError() throws {
        try super.setUpWithError()
        model = nil
        seed = folder.appendingPathComponent("seed.db")
        try FileManager.default.copyItem(at: database, to: seed)
        for (key, value) in [(PreferenceKey.method, "phonetic" as Any),
                             (Preferences.key(PreferenceKey.selection, .phonetic), "smart"),
                             (Preferences.key(PreferenceKey.charsetScope, .phonetic), 2)] {
            saved[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.set(value, forKey: key)
        }
        LimeInputController.resetModes()
        LimeInputController.secureInput = { false }
        LimeInputController.load(seed: seed, directory: folder, queue: queue, failed: { XCTFail("not prepared") })
        wait("ready") { LimeInputController.database != nil }
        queue.sync {}
        first = TestHost()
        first.bundle = "org.limeime.tests.first"
        second = TestHost()
        second.bundle = "org.limeime.tests.second"
        one = LimeInputController()
        two = LimeInputController()
    }

    override func tearDownWithError() throws {
        gate.signal()
        queue.sync {}
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        one.commitComposition(first)
        two.commitComposition(second)
        one = nil
        two = nil
        for (key, value) in saved { UserDefaults.standard.set(value, forKey: key) }
        LimeInputController.secureInput = secureInput
        LimeInputController.database = nil
        LimeInputController.seed = nil
        try super.tearDownWithError()
    }

    private func wait(_ what: String, _ done: () -> Bool) {
        let limit = Date().addingTimeInterval(60)
        while !done(), Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(done(), what)
    }

    private func event(_ code: Int, _ characters: String) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: false, keyCode: UInt16(code)))
    }

    @discardableResult
    private func type(_ keys: String, _ controller: LimeInputController, _ host: TestHost) throws -> [Bool] {
        try keys.map { controller.handle(try event(try XCTUnwrap(codes[$0]), String($0)), client: host) }
    }

    /// A new lime.db: the code su3 has only 測.
    private func otherDatabase() throws -> URL {
        let file = folder.appendingPathComponent("other-" + UUID().uuidString + ".db")
        try FileManager.default.copyItem(at: seed, to: file)
        try Database.sql(file, ["DELETE FROM phonetic WHERE code='su3' AND word<>'你'",
                                "UPDATE phonetic SET word='測' WHERE code='su3'"])
        return file
    }

    private func rows() throws -> String? {
        try Database.sql(database, ["SELECT group_concat(word) FROM phonetic WHERE code='su3'"])
    }

    private func leftovers() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("lime.db") && !$0.hasSuffix("-wal") && !$0.hasSuffix("-shm") }.sorted()
    }

    /// Start a replacement and stop it while keys are held.
    private var result: Error??
    private func replaceAndStop(with file: URL) {
        result = nil
        var stopped = false
        LimeInputController.replaceDatabase(with: file, queue: queue, step: { [reached, gate] step in
            guard step == .settled else { return }
            reached.signal()
            gate.wait()
        }, completion: { self.result = .some($0) })
        wait("stopped") { stopped = stopped || reached.wait(timeout: .now()) == .success; return stopped }
    }

    private func finishReplacement() -> Error? {
        gate.signal()
        wait("replaced") { result != nil }
        return result ?? nil
    }

    func testEverySessionCommitsAndItsKeysAreHeldAndTypedWithTheNewFile() throws {
        try type("su3cl3", one, first)
        try type("su3", two, second)
        XCTAssertEqual([first.marked, second.marked], ["你好", "你"])
        replaceAndStop(with: try otherDatabase())
        XCTAssertEqual([first.text, second.text], ["你好", "你"], "both sessions, not only the focused one")
        XCTAssertEqual(try type("su3\r", two, second), [true, true, true, true])
        XCTAssertEqual(try type("su3\r", one, first), [true, true, true, true])
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual([first.text + first.marked, second.text + second.marked], ["你好", "你"])
        XCTAssertNil(finishReplacement())
        XCTAssertEqual([first.text, second.text], ["你好測", "你測"])
        XCTAssertEqual(try leftovers(), ["lime.db"])
        try type("su3\r", two, second)
        XCTAssertEqual(second.text, "你測測")
    }

    func testAnErrorAtAnyStepKeepsTheOldFileAndTypingGoesOn() throws {
        struct Stop: Error {}
        let old = try rows()
        let file = try otherDatabase()
        for (number, place) in Replacement.Step.allCases.enumerated() {
            try type("su3", one, first)
            var failure: Error??
            LimeInputController.replaceDatabase(with: file, queue: queue, step: { if $0 == place { throw Stop() } },
                                                completion: { failure = .some($0) })
            wait("ended") { failure != nil }
            XCTAssertTrue((failure ?? nil) is Stop, "\(place)")
            XCTAssertEqual(try rows(), old, "\(place)")
            XCTAssertEqual(try leftovers(), ["lime.db"], "\(place)")
            try type("su3\r", one, first)
            XCTAssertEqual(first.text, String(repeating: "你", count: 2 * (number + 1)), "\(place)")
        }
    }

    func testAFileThatCannotBeUsedIsRefusedBeforeTypingStops() throws {
        let file = folder.appendingPathComponent("broken.db")
        try Data("not a database".utf8).write(to: file)
        let old = try rows()
        try type("su3", one, first)
        var failure: Error??
        LimeInputController.replaceDatabase(with: file, queue: queue, completion: { failure = .some($0) })
        wait("ended") { failure != nil }
        XCTAssertNotNil(failure ?? nil)
        XCTAssertEqual(first.marked, "你", "the composition was not touched")
        XCTAssertEqual(try rows(), old)
        XCTAssertEqual(try leftovers(), ["lime.db"])
    }

    func testAStopBetweenTwoStepsLeavesOneCompleteDatabase() throws {
        struct Stop: Error {}
        let old = try rows()
        _ = try Replacement.stage(try otherDatabase(), live: database, seed: seed)
        var seen: [Replacement.Step] = []
        try Replacement.swap(database) { step in
            seen.append(step)
            // What a process that ends here leaves.
            let copy = self.folder.appendingPathComponent("copy-\(seen.count).db")
            try FileManager.default.copyItem(at: self.database, to: copy)
            XCTAssertFalse(FileManager.default.fileExists(atPath: self.database.path + "-journal"), "\(step)")
            XCTAssertFalse(Database.damaged(copy), "\(step)")
            XCTAssertEqual(try Database.sql(copy, ["SELECT group_concat(word) FROM phonetic WHERE code='su3'"]),
                           step == .renamed ? "測" : old, "\(step)")
        }
        XCTAssertEqual(seen, Replacement.Step.allCases)
        Replacement.clean(database)
        XCTAssertEqual(try leftovers(), ["lime.db"])
    }

    func testLearnedWordsOfAnOpenTextAreWrittenBeforeTheChange() throws {
        // pickAWord keeps no handle of lime.db: a held one makes the file busy in WAL mode.
        try pickAWord()
        var failure: Error??
        // The new file is made from the present one, as a merge makes it.
        LimeInputController.replaceDatabase(madeFrom: { [folder] live in
            let file = folder!.appendingPathComponent("made.db")
            try Replacement.snapshot(live, to: file)
            return file
        }, queue: queue, completion: { failure = .some($0) })
        wait("ended") { failure != nil }
        XCTAssertNil(failure ?? nil)
        XCTAssertEqual(first.text, "妳好")
        model = try Model(file: database)
        wait("learned") { uses("@su3", "妳") > 0 }
    }

    func testABatchOfTheOldFileHasNoEffectOnTheNewOne() throws {
        var old: Model? = try Model(file: database)
        _ = old!.words("phonetic", "su3")
        let generation = lime_model_generation(old!.handle)
        XCTAssertTrue(Learning(generation: generation, pick: Learning.Pick(before: "你", word: "現詞")).write(to: old!))
        old = nil
        var failure: Error??
        LimeInputController.replaceDatabase(with: try otherDatabase(), queue: queue, completion: { failure = .some($0) })
        wait("ended") { failure != nil }
        XCTAssertNil(failure ?? nil)
        let new = try Model(file: database)
        _ = Learning(generation: generation, pick: Learning.Pick(before: "你", word: "舊詞甲")).write(to: new)
        _ = Learning(records: [(context: "", word: "舊詞乙")], wordCount: 1, generation: generation).write(to: new)
        XCTAssertEqual(try Database.sql(database, ["SELECT count(*) FROM ngram WHERE word IN ('舊詞甲','舊詞乙')"]), "0")
    }

    func testAPasswordFieldHoldsAndLearnsNothing() throws {
        replaceAndStop(with: try otherDatabase())
        LimeInputController.secureInput = { true }
        first.secure = true
        XCTAssertEqual(try type("su3\r", one, first), [false, false, false, false])
        XCTAssertNil(finishReplacement())
        XCTAssertEqual(first.text + first.marked, "")
        XCTAssertEqual(try Database.sql(database, ["SELECT count(*) FROM ngram WHERE userscore>0"]),
                       try Database.sql(seed, ["SELECT count(*) FROM ngram WHERE userscore>0"]))
    }

    private func event(_ code: Int, _ characters: String, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: 0, context: nil, characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: false, keyCode: UInt16(code)))
    }

    private func replace(with file: URL) {
        var failure: Error??
        LimeInputController.replaceDatabase(with: file, queue: queue, completion: { failure = .some($0) })
        wait("ended") { failure != nil }
        XCTAssertNil(failure ?? nil)
    }

    func testAnOpenCodeIsTypedAgainWithTheNewFileBeforeTheHeldKeys() throws {
        try type("su", one, first)
        XCTAssertNotEqual(first.marked, "")
        replaceAndStop(with: try otherDatabase())
        XCTAssertEqual(first.text + first.marked, "", "the code is not left in the application")
        XCTAssertEqual(try type("3", one, first), [true])
        XCTAssertNil(finishReplacement())
        XCTAssertEqual(first.marked, "測")
    }

    func testAnOpenCodeOfAPasswordFieldIsNotHeld() throws {
        try type("su", one, first)
        var failure: Error??
        LimeInputController.replaceDatabase(with: try otherDatabase(), queue: queue, completion: { failure = .some($0) })
        first.secure = true
        LimeInputController.secureInput = { true }
        wait("ended") { failure != nil }
        first.secure = false
        LimeInputController.secureInput = { false }
        XCTAssertEqual(first.text + first.marked, "")
    }

    /// lime.db after the rename is unusable, and the old file cannot take its place.
    func testThePreviousFileStaysAndComesBackIfTheUndoFails() throws {
        // The old file differs from the seed, so that a new copy of the seed does not look like it.
        try Database.sql(database, ["DELETE FROM phonetic WHERE code='su3' AND word<>'你'",
                                    "UPDATE phonetic SET word='舊' WHERE code='su3'"])
        var failure: Error??
        LimeInputController.replaceDatabase(with: try otherDatabase(), queue: queue, step: { [database] step in
            guard step == .renamed else { return }
            // A folder with a file in it: it does not open, and no file can be renamed onto it.
            try FileManager.default.removeItem(at: database!)
            try FileManager.default.createDirectory(at: database!, withIntermediateDirectories: false)
            try Data().write(to: database!.appendingPathComponent("in"))
        }, completion: { failure = .some($0) })
        wait("ended") { failure != nil }
        XCTAssertNotNil(failure ?? nil)
        XCTAssertTrue(FileManager.default.fileExists(atPath: Replacement.previous(database).path))
        try type("su3\r", one, first)
        XCTAssertEqual(try rows(), "舊")
        XCTAssertEqual(first.text, "舊")
    }

    func testAStartTakesThePreviousFileIfLimeDbDoesNotOpen() throws {
        let marked = try otherDatabase()
        try FileManager.default.moveItem(at: marked, to: Replacement.previous(database))
        try Data("not a database".utf8).write(to: database)
        LimeInputController.database = nil
        LimeInputController.load(seed: seed, directory: folder, queue: queue, failed: { XCTFail("not prepared") })
        wait("ready") { LimeInputController.database != nil }
        queue.sync {}
        XCTAssertEqual(try rows(), "測")
    }

    func testHeldKeysOfAnApplicationWithoutTheFocusShowNothingAndKeepTheModeOfTheOther() throws {
        let delay = LimeInputController.idleNoticeDelay
        LimeInputController.idleNoticeDelay = 0.2
        defer { LimeInputController.idleNoticeDelay = delay }
        replaceAndStop(with: try otherDatabase())
        try type("su3", one, first)
        // The user goes to the second application and types English there.
        XCTAssertTrue(two.handle(try event(kVK_Space, " ", [.control]), client: second))
        XCTAssertNil(finishReplacement())
        XCTAssertEqual(two.menu().item(withTitle: "英數模式")?.state, .on)
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        XCTAssertFalse(NSApp.windows.contains { window in
            window.isVisible && window.contentView?.subviews.contains { ($0 as? NSTextField)?.stringValue == "中文" } == true
        })
    }

    private func signalLater() {
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { [gate] in gate.signal() }
    }

    func testAnArrowComesAfterTheHeldText() throws {
        replaceAndStop(with: try otherDatabase())
        try type("su3cl3", one, first)
        signalLater()
        XCTAssertTrue(one.handle(try event(kVK_LeftArrow, "\u{F702}", .function), client: first))
        // The sentence has the word of the new file, and the arrow has moved in it.
        XCTAssertEqual(first.marked, "測好")
        XCTAssertEqual(first.markedSelection.location, 1)
        wait("replaced") { result != nil }
    }

    func testACommandShortcutComesAfterTheHeldText() throws {
        replaceAndStop(with: try otherDatabase())
        try type("su3", one, first)
        signalLater()
        XCTAssertFalse(one.handle(try event(kVK_ANSI_S, "s", .command), client: first))
        XCTAssertEqual(first.text, "測", "the text is in the application before it gets the shortcut")
        wait("replaced") { result != nil }
    }

    func testAnArrowDuringThePreparationOfAMergeDoesNotWaitAndTheChangeEnds() throws {
        let file = try otherDatabase()
        var failure: Error??
        LimeInputController.replaceDatabase(madeFrom: { [reached, gate] _ in
            reached.signal()
            gate.wait()
            return file
        }, queue: queue, completion: { failure = .some($0) })
        var stopped = false
        wait("stopped") { stopped = stopped || reached.wait(timeout: .now()) == .success; return stopped }
        // Typing goes on while the new file is made. The signal comes also if a key waits for it.
        signalLater()
        try type("su3cl3", one, first)
        XCTAssertEqual(first.marked, "你好")
        XCTAssertTrue(one.handle(try event(kVK_LeftArrow, "\u{F702}", .function), client: first))
        XCTAssertEqual(first.markedSelection.location, 1)
        wait("ended") { failure != nil }
        XCTAssertNil(failure ?? nil)
    }

    func testAnArrowDuringASlowSwapWaitsForItsEndAndIsNotDropped() throws {
        replaceAndStop(with: try otherDatabase())
        try type("su3cl3", one, first)
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { [gate] in gate.signal() }
        let start = Date()
        XCTAssertTrue(one.handle(try event(kVK_LeftArrow, "\u{F702}", .function), client: first))
        XCTAssertGreaterThan(Date().timeIntervalSince(start), 2.5)
        XCTAssertEqual(first.marked, "測好")
        XCTAssertEqual(first.markedSelection.location, 1, "the arrow came after the held text")
        wait("replaced") { result != nil }
    }

    /// Take the write lock of lime.db, as another writer does.
    private func lockDatabase() throws -> OpaquePointer {
        var connection: OpaquePointer?
        XCTAssertEqual(sqlite3_open(database.path, &connection), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(connection, "BEGIN IMMEDIATE", nil, nil, nil), SQLITE_OK)
        return try XCTUnwrap(connection)
    }

    private func unlock(_ connection: OpaquePointer) {
        sqlite3_exec(connection, "ROLLBACK", nil, nil, nil)
        sqlite3_close(connection)
    }

    /// An open sentence in which 妳 is picked: its commit learns 妳.
    private func pickAWord() throws {
        try type("su3cl3", one, first)
        for (code, key) in [(kVK_Home, "\u{F729}"), (kVK_DownArrow, "\u{F701}")] {
            XCTAssertTrue(one.handle(try event(code, key), client: first))
        }
        let document = try XCTUnwrap(one.document)
        let page = try XCTUnwrap(document.page)
        document.click(try XCTUnwrap(page.words.firstIndex(of: "妳")), revision: page.revision, client: first.makeClient())
        XCTAssertEqual(first.marked, "妳好")
    }

    func testTheLiveFileUsesWAL() throws {
        XCTAssertEqual(try Database.sql(database, ["PRAGMA journal_mode"]), "wal")
        replace(with: try otherDatabase())
        XCTAssertEqual(try Database.sql(database, ["PRAGMA journal_mode"]), "wal")
    }

    func testAWordLearnedWhileTheFileIsBusyIsWrittenLater() throws {
        try pickAWord()
        let lock = try lockDatabase()
        let start = Date()
        one.commitComposition(first)
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.5, "the typing thread does not wait for the file")
        XCTAssertEqual(first.text, "妳好")
        unlock(lock)
        model = try Model(file: database)
        wait("learned") { uses("@su3", "妳") > 0 }
    }

    func testWaitingWordsAreWrittenBeforeAChange() throws {
        try pickAWord()
        let lock = try lockDatabase()
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) { [self] in unlock(lock) }
        var failure: Error??
        one.commitComposition(first)
        XCTAssertFalse(LearningQueue.shared.isEmpty)
        var waiting: Bool?
        var copied: String?
        LimeInputController.changeDatabase(queue: queue, write: { file in
            waiting = !LearningQueue.shared.isEmpty
            copied = try Database.sql(file, ["SELECT coalesce(sum(userscore),0) FROM ngram WHERE word='妳'"])
        }, completion: { failure = .some($0) })
        wait("ended") { failure != nil }
        XCTAssertNil(failure ?? nil)
        XCTAssertEqual(waiting, false, "the words are in the file before the change writes")
        XCTAssertNotEqual(copied, "0", "and in the copy")
        model = try Model(file: database)
        XCTAssertGreaterThan(uses("@su3", "妳"), 0)
    }

    /// The change commits the open sentence. Its word is in lime.db and, a moment after the swap, in the new file.
    func testAWordThatTheChangeItselfCommitsIsInTheNewFile() throws {
        try pickAWord()
        var failure: Error??
        LimeInputController.changeDatabase(queue: queue, write: { _ in }, completion: { failure = .some($0) })
        wait("ended") { failure != nil }
        XCTAssertNil(failure ?? nil)
        XCTAssertEqual(first.text, "妳好")
        wait("learned") { (try? count("妳")) != "0" }
    }

    func testACodeInTheMiddleOfASentenceComesBackAtItsPlace() throws {
        try type("su3cl3", one, first)
        XCTAssertTrue(one.handle(try event(kVK_LeftArrow, "\u{F702}", .function), client: first))
        try type("su", one, first)
        replaceAndStop(with: try otherDatabase())
        XCTAssertEqual(first.shown, "你好")
        try type("3", one, first)
        XCTAssertNil(finishReplacement())
        XCTAssertEqual(first.shown, "你測好")
    }

    func testWaitingWordsAreWrittenWhenTheInputMethodEnds() throws {
        try pickAWord()
        let lock = try lockDatabase()
        one.commitComposition(first)
        XCTAssertFalse(LearningQueue.shared.isEmpty)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { [self] in unlock(lock) }
        Termination().applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        LearningQueue.shared.ended = false
        XCTAssertTrue(LearningQueue.shared.isEmpty, "nothing waits when the end goes on")
        wait("written") { LearningQueue.shared.isEmpty }
        model = try Model(file: database)
        XCTAssertGreaterThan(uses("@su3", "妳"), 0)
    }

    /// The signal that a logout can send. The test process must not end.
    func testSigtermWritesTheWaitingWordsBeforeTheProcessEnds() throws {
        let termination = Termination()
        let signalled = DispatchSemaphore(value: 0)
        var waiting: Bool?
        termination.end = {
            waiting = !LearningQueue.shared.isEmpty
            signalled.signal()
        }
        termination.watchSignal()
        defer {
            termination.stopWatching()
            LearningQueue.shared.ended = false
        }
        try pickAWord()
        let lock = try lockDatabase()
        one.commitComposition(first)
        XCTAssertFalse(LearningQueue.shared.isEmpty)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { [self] in unlock(lock) }
        kill(getpid(), SIGTERM)
        XCTAssertEqual(signalled.wait(timeout: .now() + 10), .success)
        XCTAssertEqual(waiting, false, "nothing waits when the process ends")
        model = try Model(file: database)
        XCTAssertGreaterThan(uses("@su3", "妳"), 0)
    }

    /// The sum of the learned counts of `word`.
    private func count(_ word: String, in file: URL? = nil) throws -> String? {
        try Database.sql(file ?? database, ["SELECT coalesce(sum(userscore),0) FROM ngram WHERE word='\(word)'"])
    }

    /// Start a change whose new file is a copy of the present one, and stop it after the copy.
    private func copyAndStop(step: @escaping (Replacement.Step) throws -> Void = { _ in },
                             writing: @escaping () -> Void = {}, merged: @escaping () -> Void = {}) {
        result = nil
        var stopped = false
        LimeInputController.replaceDatabase(madeFrom: { [folder, reached, gate] live in
            let file = folder!.appendingPathComponent("made.db")
            try LearningQueue.shared.snapshot(live) { try Replacement.snapshot(live, to: file) }
            reached.signal()
            gate.wait()
            return file
        }, meanwhile: { live, staged in
            merged()
            try Replacement.join(live, staged)
        }, queue: queue, writing: writing, step: step, completion: { self.result = .some($0) })
        wait("stopped") { stopped = stopped || reached.wait(timeout: .now()) == .success; return stopped }
    }

    /// A2: the word is in lime.db at once, the new file gets it one time, and the swap needs no second merge.
    func testAWordLearnedWhileTheNewFileIsMadeIsInLimeDbAtOnceAndOneTimeInTheNewFile() throws {
        var start = Date(), held = 100.0
        var merged = false
        XCTAssertEqual(try count("妳"), "0")
        copyAndStop(writing: { start = Date() }, merged: { merged = true })
        try pickAWord()
        one.commitComposition(first)
        let learned = try count("妳")
        XCTAssertNotEqual(learned, "0", "in lime.db at once, so the end of the process loses nothing")
        gate.signal()
        wait("ended") { result != nil }
        held = Date().timeIntervalSince(start)
        XCTAssertNil(result ?? nil)
        print("MEASURE keys held: \(String(format: "%.3f", held)) s")
        XCTAssertFalse(merged, "only the queue wrote")
        wait("learned") { (try? count("妳")) != "0" }
        XCTAssertEqual(try count("妳"), learned, "not two times")
    }

    /// A word from before the copy is in the copy, and is not written a second time.
    func testAWordFromBeforeTheCopyIsNotCountedTwice() throws {
        try pickAWord()
        one.commitComposition(first)
        let learned = try count("妳")
        XCTAssertNotEqual(learned, "0")
        copyAndStop()
        gate.signal()
        wait("ended") { result != nil }
        XCTAssertNil(result ?? nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(try count("妳"), learned)
    }

    /// The close of the last other connection would move the log into lime.db. That is not a change.
    func testAConnectionThatClosesDuringTheMergeDoesNotBringASecondMerge() throws {
        var other: OpaquePointer?
        XCTAssertEqual(sqlite3_open(database.path, &other), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(other, "UPDATE phonetic SET score=score+1 WHERE code='su3'", nil, nil, nil), SQLITE_OK)
        var merged = false
        var failure: Error??
        LimeInputController.replaceDatabase(madeFrom: { [folder] live in
            let file = folder!.appendingPathComponent("made.db")
            try Replacement.snapshot(live, to: file)
            sqlite3_close(other)
            return file
        }, meanwhile: { _, _ in merged = true }, queue: queue, completion: { failure = .some($0) })
        wait("ended") { failure != nil }
        XCTAssertNil(failure ?? nil)
        XCTAssertFalse(merged)
    }

    /// A change that fails keeps the old file, which has the words already.
    func testWordsLearnedDuringAChangeThatFailsAreInTheOldFileOneTime() throws {
        struct Stop: Error {}
        copyAndStop(step: { _ in throw Stop() })
        try pickAWord()
        one.commitComposition(first)
        let learned = try count("妳")
        XCTAssertNotEqual(learned, "0")
        gate.signal()
        wait("ended") { result != nil }
        XCTAssertTrue((result ?? nil) is Stop)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(try count("妳"), learned)
    }

    /// A new file that is not made from the present one gets the words from the start of the change.
    func testAWordLearnedWhileAnotherFileIsPreparedGoesIntoIt() throws {
        let file = try otherDatabase()
        var failure: Error??
        var stopped = false
        LimeInputController.replaceDatabase(madeFrom: { [reached, gate] _ in
            reached.signal()
            gate.wait()
            return file
        }, from: .other, meanwhile: { _, _ in }, queue: queue, completion: { failure = .some($0) })
        wait("stopped") { stopped = stopped || reached.wait(timeout: .now()) == .success; return stopped }
        try pickAWord()
        one.commitComposition(first)
        gate.signal()
        wait("ended") { failure != nil }
        XCTAssertNil(failure ?? nil)
        wait("learned") { (try? count("妳")) != "0" }
    }

    /// A2: 還原預設資料庫 takes a sentence that is still open as typed before the button.
    func testASentenceOpenAtTheButtonDoesNotGoIntoTheDefaultDatabase() throws {
        let before = try count("妳", in: seed)
        DatabaseActions.queue = queue
        defer { DatabaseActions.queue = .global(qos: .userInitiated) }
        try pickAWord()
        var failure: Error??
        DatabaseActions.restoreDefault { failure = .some($0) }
        wait("ended") { failure != nil }
        XCTAssertNil(failure ?? nil)
        XCTAssertEqual(first.text, "妳好")
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(try count("妳"), before)
    }

    /// A3.
    func testASwapThatCannotBeTakenBackKeepsThePreviousFileAndTheSafetyBackup() throws {
        struct Stop: Error {}
        DatabaseActions.queue = queue
        defer { DatabaseActions.queue = .global(qos: .userInitiated) }
        let file = folder.appendingPathComponent("backup.zip")
        var failure: Error??
        DatabaseActions.backup(to: file) { failure = .some($0) }
        wait("backed up") { failure != nil }
        XCTAssertNil(failure ?? nil)
        let previous = Replacement.previous(database)
        failure = nil
        DatabaseActions.restore(file, kind: try MacDatabasePackage.kind(of: file), step: { step in
            guard step == .renamed else { return }
            // A folder cannot be renamed onto a file, so the old file cannot take its place again.
            try FileManager.default.removeItem(at: previous)
            try FileManager.default.createDirectory(at: previous, withIntermediateDirectories: false)
            try Data().write(to: previous.appendingPathComponent("in"))
            throw Stop()
        }, completion: { failure = .some($0) })
        wait("ended") { failure != nil }
        let kept = try XCTUnwrap((failure ?? nil) as? NewDataKeptOld)
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.file.path), "the safety backup")
        XCTAssertTrue(FileManager.default.fileExists(atPath: previous.path))
    }

    /// B2: tables change on a clone while typing goes on.
    func testAChangeOfTablesIsMadeOnACloneWhileTypingGoesOn() throws {
        var failure: Error??
        var stopped = false
        var target: URL?
        LimeInputController.changeDatabase(queue: queue, write: { [reached, gate] file in
            target = file
            try Database.sql(file, ["DELETE FROM phonetic WHERE code='su3' AND word<>'你'",
                                    "UPDATE phonetic SET word='測' WHERE code='su3'"])
            reached.signal()
            gate.wait()
        }, completion: { failure = .some($0) })
        wait("stopped") { stopped = stopped || reached.wait(timeout: .now()) == .success; return stopped }
        XCTAssertNotEqual(target?.path, database.path)
        // Before the correction these keys were held for the whole write.
        signalLater()
        try type("su3cl3", one, first)
        XCTAssertEqual(first.marked, "你好")
        XCTAssertEqual(try rows()?.hasPrefix("你"), true, "lime.db has not changed")
        wait("ended") { failure != nil }
        XCTAssertNil(failure ?? nil)
        XCTAssertEqual(try rows(), "測")
    }

    func testAWriteOfAnotherProgramDuringAChangeOfTablesEndsItAsBusy() throws {
        var failure: Error??
        let live: URL = database
        LimeInputController.changeDatabase(queue: queue, write: { file in
            try Database.sql(file, ["DELETE FROM phonetic WHERE code='su3'"])
            try Database.sql(live, ["UPDATE phonetic SET score=score+1 WHERE code='su3'"])
        }, completion: { failure = .some($0) })
        wait("ended") { failure != nil }
        XCTAssertEqual((failure ?? nil) as? LimeInputController.ChangeFailure, .busy)
        XCTAssertEqual(try rows()?.hasPrefix("你"), true)
        XCTAssertEqual(try leftovers(), ["lime.db"])
    }

    /// B3.
    func testA英數ToggleDuringASwapComposesTheHeldCodeWithTheNewFile() throws {
        try type("su", one, first)
        replaceAndStop(with: try otherDatabase())
        try type("3", one, first)
        signalLater()
        XCTAssertTrue(one.handle(try event(kVK_Space, " ", [.control]), client: first))
        XCTAssertEqual(first.text, "測", "not the Latin keys")
        wait("replaced") { result != nil }
    }

    /// B4.
    func testTextOfTheEditorStaysWhileAPasswordFieldHasTheInput() throws {
        replaceAndStop(with: try otherDatabase())
        try type("su3\r", one, first)
        LimeInputController.secureInput = { true }
        XCTAssertNil(finishReplacement())
        XCTAssertEqual(first.text + first.marked, "", "nothing into the password field")
        LimeInputController.secureInput = { false }
        try type("su3\r", one, first)
        XCTAssertEqual(first.text, "測測")
    }

    /// B5, as the iPad: the last method can go, and the keys are then English.
    func testWithoutAnyMethodTheKeysGoToTheApplication() throws {
        let off = Preferences.offMethods, available = Preferences.availableMethods
        defer {
            Preferences.offMethods = off
            Preferences.availableMethods = available
        }
        var failure: Error??
        LimeInputController.changeDatabase(queue: queue, write: { file in
            for table in MacTables.tables { try MacTables.remove(table, preserveLearning: true, from: file) }
            try Database.sql(file, ["DELETE FROM array40"])
        }, completion: { failure = .some($0) })
        wait("ended") { failure != nil }
        XCTAssertNil(failure ?? nil)
        XCTAssertEqual(Preferences.enabledMethods, [])
        XCTAssertEqual(try type("su3", one, first), [false, false, false])
        XCTAssertEqual(first.text + first.marked, "")
    }

    func testTheLastMethodCanBeTurnedOffAndChineseComesBackWhenItIsOnAgain() throws {
        MacSettingsHooks.install()
        let off = Preferences.offMethods
        defer { Preferences.offMethods = off }
        let page = MethodsModel()
        page.refresh()
        func set(_ table: String, _ on: Bool) {
            XCTAssertTrue(page.canSwitch(table), "the switch of \(table)")
            page.setOn(table, on)
            wait("written") { page.busy == nil }
            XCTAssertNil(page.message[table])
        }
        try type("su3\r", one, first)
        XCTAssertEqual(first.text, "你")
        for table in ["array", "cj", "dayi", "phonetic"] { set(table, false) }
        XCTAssertEqual(Preferences.enabledMethods, [])
        XCTAssertEqual(try type("su3", one, first), [false, false, false])
        XCTAssertEqual(first.text + first.marked, "你")
        set("phonetic", true)
        try type("su3", one, first)
        XCTAssertEqual(first.marked, "你")
    }

    /// C2: a refusal that can pass, as a full disk, keeps the word.
    func testAWordThatCannotBeWrittenIsKeptAndWrittenLater() throws {
        try Database.sql(database, ["CREATE TRIGGER full_1 BEFORE INSERT ON ngram BEGIN SELECT RAISE(ABORT,'full'); END",
                                    "CREATE TRIGGER full_2 BEFORE UPDATE ON ngram BEGIN SELECT RAISE(ABORT,'full'); END"])
        let used = try Model(file: database)
        LearningQueue.shared.save(Learning(records: [(context: "", word: "等待詞")], wordCount: 1), to: used)
        wait("kept") { LearningQueue.shared.kept == 1 }
        XCTAssertEqual(try count("等待詞"), "0")
        try Database.sql(database, ["DROP TRIGGER full_1", "DROP TRIGGER full_2"])
        LearningQueue.shared.retry()
        wait("written") { (try? count("等待詞")) != "0" }
        XCTAssertEqual(LearningQueue.shared.kept, 0)
    }

    /// Not a check of a limit: it reports the time of the merge that runs while keys are held only if lime.db changed
    /// for a reason other than learning.
    func testTheTimeOfTheLastMergeBeforeTheSwap() throws {
        let staged = try Replacement.stage(try otherDatabase(), live: database, seed: seed)
        let start = Date()
        try Replacement.join(database, staged)
        let size = (try FileManager.default.attributesOfItem(atPath: database.path)[.size] as? Int) ?? 0
        print("MEASURE last merge: \(String(format: "%.2f", Date().timeIntervalSince(start))) s for lime.db of \(size) bytes")
        Replacement.clean(database)
    }

    func testAWriteIntoThePresentFileClosesTheSessionsAndTheNextKeyUsesIt() throws {
        try type("su3", one, first)
        var failure: Error??
        LimeInputController.changeDatabase(queue: queue, write: { live in
            try Database.sql(live, ["BEGIN", "DELETE FROM phonetic WHERE code='su3' AND word<>'你'",
                                    "UPDATE phonetic SET word='測' WHERE code='su3'", "COMMIT"])
        }, completion: { failure = .some($0) })
        wait("ended") { failure != nil }
        XCTAssertNil(failure ?? nil)
        XCTAssertEqual(first.text, "你")
        try type("su3\r", one, first)
        XCTAssertEqual(first.text, "你測")
    }
}

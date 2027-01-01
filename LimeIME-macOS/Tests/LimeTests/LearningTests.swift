import XCTest
@testable import LimeMacCore
@testable import LIME

/// The real Client of LIME, the real database writer, and applications of three kinds.
final class LearningTests: Fixture {
    private let kinds = [("com.apple.TextEdit", true), ("com.example.OtherApp", true), ("com.example.NoText", false)]

    private func host(_ kind: (String, Bool)) -> TestHost {
        let host = TestHost()
        host.bundle = kind.0
        host.reports = kind.1
        return host
    }

    private func document(_ selection: SelectionMode) throws -> LimeMacCore.Document {
        var options = Options()
        options.selection = selection
        // Unicode ExtAB lists the whole table, which these tests compare with.
        options.charsetScope = 2
        return Document(model: try Model(file: database), next: try NextWords(file: database), options: options)
    }

    private func type(_ keys: String, _ document: LimeMacCore.Document, _ client: Client) {
        for key in keys {
            XCTAssertTrue(document.handle(key == " " ? .space : .character(key), client: client), "key \(key)")
        }
    }

    private func pick(_ word: String, _ document: LimeMacCore.Document, _ client: Client) throws {
        let page = try XCTUnwrap(document.page)
        let index = try XCTUnwrap(page.words.firstIndex(of: word))
        document.click(index, revision: page.revision, client: client)
    }

    private func waitForNextWords(_ document: LimeMacCore.Document) throws {
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in document.page?.suggestions == true }, object: nil)
        wait(for: [shown], timeout: 5)
    }

    private func learnedNext(after before: String) throws -> [String] {
        return try NextWords(file: database).words(before, last: 1).filter { $0.kind & 1 != 0 }.map(\.text)
    }

    private func learning() throws -> String? {
        return try Database.sql(database, ["SELECT count(*)||' '||total(userscore)||' '||total(customorder) FROM ngram"])
    }

    func testEveryApplicationGetsContextPreselectionNextWordsAndLearning() throws {
        for (number, kind) in kinds.enumerated() {
            let host = host(kind), client = host.makeClient()
            let doc = try document(.preselect)
            type("wu0 1", doc, client)
            try waitForNextWords(doc)
            type("fu4", doc, client)
            let page = try XCTUnwrap(doc.page)
            XCTAssertEqual(page.words[page.selected], "氣", kind.0)
            XCTAssertEqual(page.words, model.words("phonetic", "fu4"), "Candidates never move")
            let word = page.words[number + 2]
            try pick(word, doc, client)
            XCTAssertEqual(host.attempts, ["天", word])
            XCTAssertTrue(try learnedNext(after: "天").contains(word), kind.0)
        }
        // Everything is in the one lime.db and is there after it is opened again.
        model = try Model(file: database)
        let words = model.words("phonetic", "fu4")
        XCTAssertEqual(try learnedNext(after: "天").filter(words.contains).count, kinds.count)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["lime.db"])
    }

    /// DIME 2 has no next words without preceding text, so it highlights the first candidate.
    func testPreselectionWithoutPrecedingTextHighlightsTheFirstCandidate() throws {
        let word = model.words("phonetic", "fu4")[3]
        for kind in kinds {
            let client = host(kind).makeClient()
            let doc = try document(.preselect)
            type("fu4", doc, client)
            XCTAssertEqual(doc.page?.selected, 0, kind.0)
            try pick(word, doc, client)
        }
    }

    func testSmartSelectionLearnsInAnApplicationWithoutText() throws {
        let client = host(kinds[2]).makeClient()
        let doc = try document(.smart)
        type("su3cl3", doc, client)
        _ = doc.handle(.home, client: client)
        _ = doc.handle(.down, client: client)
        try pick("妳", doc, client)
        _ = doc.handle(.enter, client: client)
        XCTAssertGreaterThan(uses("@su3", "妳"), 0)
        model = try Model(file: database)
        XCTAssertGreaterThan(uses("@su3", "妳"), 0)
    }

    func testFirstNextWordIsLearnedAsAPair() throws {
        let client = host(kinds[1]).makeClient()
        let doc = try document(.manual)
        type("wu0 1", doc, client)
        try waitForNextWords(doc)
        let word = try XCTUnwrap(doc.page?.words.first)
        XCTAssertTrue(doc.handle(.shiftedDigit("1"), client: client))
        XCTAssertTrue(try learnedNext(after: "天").contains(word))
    }

    func testSecureInputWritesNothing() throws {
        let before = try learning()
        for selection in SelectionMode.allCases {
            let host = host(kinds[1]), client = host.makeClient()
            let doc = try document(selection)
            host.secure = true
            for key in "wu0 1" { XCTAssertFalse(doc.handle(.character(key), client: client)) }
            XCTAssertTrue(host.attempts.isEmpty)
            XCTAssertTrue(host.marked.isEmpty)
            XCTAssertNil(doc.page)
        }
        // Secure input begins during a sentence.
        let host = host(kinds[0]), client = host.makeClient()
        let doc = try document(.smart)
        type("su3cl3", doc, client)
        host.secure = true
        doc.finish(client)
        XCTAssertTrue(host.attempts.isEmpty)
        XCTAssertEqual(try learning(), before)
    }

    func testContextDoesNotPassToAnotherDocumentOrPlace() throws {
        func highlighted(_ doc: LimeMacCore.Document, _ client: Client) throws -> Int {
            type("fu4", doc, client)
            let index = try XCTUnwrap(doc.page).selected
            _ = doc.handle(.escape, client: client)
            return index
        }
        for kind in kinds {
            let first = host(kind).makeClient()
            let doc = try document(.preselect)
            type("wu0 1", doc, first)
            XCTAssertNotEqual(try highlighted(doc, first), 0, kind.0)
            let other = try highlighted(try document(.preselect), host(kind).makeClient())
            XCTAssertEqual(other, 0, "Another document: " + kind.0)
            // A click.
            let clicked = host(kind)
            let client = clicked.makeClient()
            let next = try document(.preselect)
            type("wu0 1", next, client)
            clicked.text = ""
            next.resetContext(client)
            XCTAssertEqual(try highlighted(next, client), 0, kind.0)
        }
        // A reported caret in another place, without a click.
        let moved = host(kinds[0]), client = moved.makeClient()
        let doc = try document(.preselect)
        type("wu0 1", doc, client)
        moved.text = ""
        XCTAssertEqual(try highlighted(doc, client), 0)
        // A key that the application gets.
        let passed = host(kinds[2]).makeClient()
        let last = try document(.preselect)
        type("wu0 1", last, passed)
        XCTAssertFalse(last.handle(.pass, client: passed))
        XCTAssertEqual(try highlighted(last, passed), 0)
    }

    func testReentrantCallbackSendsTheTextOnce() throws {
        let host = host(kinds[0]), client = host.makeClient()
        let doc = try document(.smart)
        type("su3cl3", doc, client)
        host.afterInsert = { doc.finish(client) }
        XCTAssertTrue(doc.handle(.enter, client: client))
        XCTAssertEqual(host.attempts, ["你好"])
    }

    func testMissingAndDamagedDatabasesRecover() throws {
        let seed = folder.appendingPathComponent("seed")
        try FileManager.default.copyItem(at: database, to: seed)
        let manager = FileManager.default
        for (name, damage) in [
            ("missing", { (file: URL) in try manager.removeItem(at: file) }),
            ("garbage", { try Data(repeating: 7, count: 8192).write(to: $0) }),
            ("truncated", { let handle = try FileHandle(forWritingTo: $0)
                            try handle.truncate(atOffset: 300_000)
                            try handle.close() }),
            ("directory", { try manager.removeItem(at: $0)
                            try manager.createDirectory(at: $0, withIntermediateDirectories: false) })
        ] {
            let directory = folder.appendingPathComponent(name)
            let file = try Database.prepare(seed: seed, directory: directory)
            try damage(file)
            XCTAssertEqual(try Database.prepare(seed: seed, directory: directory).path, file.path)
            XCTAssertEqual(try Model(file: file).words("phonetic", "su3").first, "你", name)
            let aside = try manager.contentsOfDirectory(atPath: directory.path).filter { $0.contains(".damaged-") }
            XCTAssertEqual(aside.count, name == "missing" ? 0 : 1, name)
        }
    }

    func testLearningSurvivesAnUpdateAndAFileWithoutPermission() throws {
        let seed = folder.appendingPathComponent("seed")
        try FileManager.default.copyItem(at: database, to: seed)
        let directory = folder.appendingPathComponent("profile")
        let file = try Database.prepare(seed: seed, directory: directory)
        XCTAssertTrue(Learning(pick: .init(before: "龘", word: "靐")).write(to: try Model(file: file)))
        let query = ["SELECT sum(userscore) FROM ngram WHERE word='靐'"]
        let learned = try Database.sql(file, query)
        for mode in [0o600, 0o000, 0o400] {
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
            XCTAssertEqual(try Database.prepare(seed: seed, directory: directory), file)
            XCTAssertEqual(try Database.sql(file, query), learned)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["lime.db"])
    }
}

import XCTest
@testable import LIME
@testable import LimeMacCore

/// DIME 2 options per method. The keys are written out, so these tests also build without the options.
final class MethodOptionsTests: Fixture {
    private let suite = "org.limeime.tests.options." + UUID().uuidString
    private var defaults: UserDefaults!
    private var available: [InputMethod] = []
    private let client = FakeClient()
    private var saved = [Learning]()

    override func setUpWithError() throws {
        try super.setUpWithError()
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        available = Preferences.availableMethods
        Preferences.availableMethods = InputMethod.allCases
    }

    override func tearDownWithError() throws {
        Preferences.availableMethods = available
        defaults.removePersistentDomain(forName: suite)
        try super.tearDownWithError()
    }

    private func options(_ method: String) -> Options {
        defaults.set(method, forKey: "method")
        return Preferences.options(from: defaults)
    }

    private func document(_ method: String, next: NextWords? = nil) -> Document {
        Document(model: model, next: next, options: options(method)) { [weak self] in self?.saved.append($0) }
    }

    private func type(_ keys: String, _ doc: Document) {
        for key in keys {
            XCTAssertTrue(doc.handle(key == " " ? .space : .character(key), client: client), "key \(key)")
        }
    }

    func testSmartLengthBelongsToTheMethod() {
        XCTAssertEqual(options("phonetic").smartRetention, 16)
        XCTAssertEqual(options("cj").smartRetention, 8)
        for (stored, length) in [(0, 8), (1, 16), (2, 32), (3, 64)] {
            defaults.set(stored, forKey: "smartBufferMode-cj")
            XCTAssertEqual(options("cj").smartRetention, length)
        }
        XCTAssertEqual(options("array").smartRetention, 8)
    }

    func testAStoredSmartLengthKeepsThatManyCharacters() {
        defaults.set("smart", forKey: "selectionMode-cj")
        defaults.set(1, forKey: "smartBufferMode-cj")
        let doc = document("cj")
        type(String(repeating: "a ", count: 16), doc)
        XCTAssertTrue(client.text.isEmpty)
        type("a ", doc)
        XCTAssertFalse(client.text.isEmpty)
    }

    private func pick(_ method: String) {
        let doc = document(method)
        type("su3", doc)
        XCTAssertTrue(doc.handle(.enter, client: client))
    }

    func testWithoutNextWordsAManualPickIsNotLearnedForThem() {
        pick("phonetic")
        XCTAssertEqual(saved.compactMap(\.pick).count, 1)
        saved = []
        defaults.set(false, forKey: "suggestNextWords-phonetic")
        pick("phonetic")
        XCTAssertTrue(saved.compactMap(\.pick).isEmpty)
        // 聯想預選 uses the next words itself, so it keeps learning them.
        defaults.set("preselect", forKey: "selectionMode-phonetic")
        pick("phonetic")
        XCTAssertEqual(saved.compactMap(\.pick).count, 1)
    }

    func testTheNextWordsFollowTheOptionOfTheMethod() throws {
        let next = try NextWords(file: database)
        func list() -> Bool {
            client.text = ""
            let doc = document("phonetic", next: next)
            type("su3", doc)
            XCTAssertTrue(doc.handle(.enter, client: client))
            let limit = Date().addingTimeInterval(2)
            while doc.page == nil, Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            return doc.page?.suggestions == true
        }
        defaults.set(false, forKey: "suggestNextWords-array")
        XCTAssertTrue(list(), "on by default, and another method's value changes nothing")
        defaults.set(false, forKey: "suggestNextWords-phonetic")
        XCTAssertFalse(list())
    }

    func testArrowsTurnNoPageWhenTheOptionIsOff() throws {
        for horizontal in [true, false] {
            defaults.set(horizontal, forKey: "horizontalCandidates-phonetic")
            defaults.set(false, forKey: "arrowKeyPages-phonetic")
            let doc = document("phonetic")
            type("su3", doc)
            let keys = try XCTUnwrap(doc.page).keys.count
            XCTAssertTrue(doc.handle(.pageDown, client: client))
            XCTAssertEqual(doc.page?.selected, keys)
            XCTAssertTrue(doc.handle(horizontal ? .up : .left, client: client))
            XCTAssertEqual(doc.page?.selected, keys, "horizontal \(horizontal)")
            XCTAssertTrue(doc.handle(.escape, client: client))
        }
    }

    func testSpaceTakesTheFirstWordWhenPhoneticDoesNotPage() throws {
        defaults.set(false, forKey: "spaceAsPageDown-phonetic")
        let doc = document("phonetic")
        type("su3", doc)
        let first = try XCTUnwrap(doc.page).words[0]
        type(" ", doc)
        XCTAssertEqual(client.text, first)
    }

    func testSpacePagesAnotherMethodWhenTheOptionIsOn() throws {
        defaults.set(true, forKey: "spaceAsPageDown-cj")
        let doc = document("cj")
        type("a? ", doc)
        let keys = try XCTUnwrap(doc.page).keys.count
        XCTAssertGreaterThan(try XCTUnwrap(doc.page).words.count, keys)
        type(" ", doc)
        XCTAssertEqual(doc.page?.selected, keys)
        XCTAssertTrue(client.text.isEmpty)
    }

    func testSpacePagesTheArray40Preview() throws {
        defaults.set(true, forKey: "spaceAsPageDown-array")
        defaults.set(ArrayScope.array40.rawValue, forKey: "arrayExtensions")
        let doc = document("array")
        type("a", doc)
        let keys = try XCTUnwrap(doc.page).keys.count
        XCTAssertGreaterThan(try XCTUnwrap(doc.page).words.count, keys)
        type(" ", doc)
        XCTAssertEqual(doc.page?.selected, keys)
        XCTAssertTrue(client.text.isEmpty)
    }
}

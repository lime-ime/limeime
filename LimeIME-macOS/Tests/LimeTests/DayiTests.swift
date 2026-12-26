import Carbon
import XCTest
@testable import LimeMacCore

final class DayiTests: Fixture {
    private func send(_ keys: String, to doc: Document, client: FakeClient) {
        for key in keys {
            XCTAssertTrue(doc.handle(key == " " ? .space : .character(key), client: client), "Key \(key)")
        }
    }

    private var options: Options {
        var value = Options()
        value.method = .dayi
        return value
    }

    func testDayiKeyboardAndFixedOrder() throws {
        try XCTSkipUnless(model.availableInputMethods.contains(.dayi), "Requires a seed with Dayi")
        XCTAssertEqual(model.words("dayi", "imo"), ["榕", "桐", "櫺"])
        let doc = Document(model: model, next: nil, options: options)
        let client = FakeClient()
        send("imo 'o8 6.  ; rb1  bb/5 ", to: doc, client: client)
        XCTAssertEqual(client.text, "桐只轉虫引戤")
        model = try Model(file: database)
        XCTAssertEqual(model.words("dayi", "imo"), ["榕", "桐", "櫺"])
    }

    func testPhysicalDayiAddressKeysAndModifiers() {
        let codes = [kVK_ANSI_Grave, kVK_ANSI_Quote, kVK_ANSI_LeftBracket,
                     kVK_ANSI_RightBracket, kVK_ANSI_Minus, kVK_ANSI_Backslash]
        XCTAssertEqual(codes.compactMap { DayiAddressKey(physicalKey: UInt16($0), unmodified: true) },
                       DayiAddressKey.allCases)
        XCTAssertTrue(codes.compactMap { DayiAddressKey(physicalKey: UInt16($0), unmodified: false) }.isEmpty)
        XCTAssertNil(DayiAddressKey(physicalKey: UInt16(kVK_ANSI_8), unmodified: true))
        XCTAssertFalse(DayiPreferences().addressSymbols)
    }

    func testDayiAddressesAfterEmptyCompositionAndCommittedDigits() throws {
        try XCTSkipUnless(model.availableInputMethods.contains(.dayi), "Requires a seed with Dayi")
        for mode in [SelectionMode.manual, .smart] {
            for symbols in [false, true] {
                for prefix in ["", "123"] {
                    let client = FakeClient()
                    client.text = prefix
                    var settings = options
                    settings.selection = mode
                    settings.dayi.addressSymbols = symbols
                    let doc = Document(model: model, next: nil, options: settings) { _ in
                        XCTFail("A direct address key should not learn")
                    }
                    for key in DayiAddressKey.allCases {
                        XCTAssertTrue(doc.handle(.dayiAddress(key), client: client))
                    }
                    XCTAssertEqual(client.text, prefix + (symbols ? "：，。？、；" : "巷號路街鄉鎮"))
                    XCTAssertFalse(doc.active)
                }
            }
        }
    }

    func testDayiAddressPrecedenceWithCodesSmartTextAndCandidates() throws {
        try XCTSkipUnless(model.availableInputMethods.contains(.dayi), "Requires a seed with Dayi")
        for symbols in [false, true] {
            var settings = options
            settings.dayi.addressSymbols = symbols
            let client = FakeClient()
            let direct = Document(model: model, next: nil, options: settings)
            send("o8", to: direct, client: client)
            XCTAssertTrue(direct.handle(.dayiAddress(.leftBracket), client: client))
            let suffix = symbols ? "。" : "路"
            XCTAssertEqual(client.text, suffix)
            XCTAssertTrue(client.marked.isEmpty)
            send("imo ", to: direct, client: client)
            XCTAssertTrue(direct.handle(.dayiAddress(.quote), client: client))
            send("imo ", to: direct, client: client)
            XCTAssertTrue(direct.handle(.dayiAddress(.leftBracket), client: client))
            XCTAssertEqual(client.text, suffix + "桐櫺")
            direct.suggest(["詞"], revision: direct.revision)
            XCTAssertTrue(direct.handle(.dayiAddress(.leftBracket), client: client))
            XCTAssertEqual(client.text, suffix + "桐櫺" + suffix)

            settings.selection = .smart
            let smart = Document(model: model, next: nil, options: settings)
            send("o8 ", to: smart, client: client)
            let composed = client.marked
            XCTAssertFalse(composed.isEmpty)
            send("im", to: smart, client: client)
            XCTAssertTrue(smart.handle(.dayiAddress(.leftBracket), client: client))
            XCTAssertEqual(client.text, suffix + "桐櫺" + suffix + composed + suffix)
            XCTAssertTrue(client.marked.isEmpty)
            client.isSecure = true
            XCTAssertFalse(smart.handle(.dayiAddress(.quote), client: client))
        }
    }

    func testExistingProfileWithoutDayiStaysUnchanged() throws {
        try XCTSkipUnless(model.availableInputMethods.contains(.dayi), "Requires a seed with Dayi")
        guard let path = ProcessInfo.processInfo.environment["LIME_BASE_DATABASE"] else {
            throw XCTSkip("Requires the original seed without Dayi")
        }
        let base = URL(fileURLWithPath: path)
        let existing = folder.appendingPathComponent("existing")
        let profile = try Database.prepare(seed: base, directory: existing)
        let fileManager = FileManager.default
        let number = try fileManager.attributesOfItem(atPath: profile.path)[.systemFileNumber] as? NSNumber
        XCTAssertEqual(try Database.prepare(seed: database, directory: existing), profile)
        let current = try Model(file: profile, readOnly: true)
        XCTAssertEqual(current.availableInputMethods, [.phonetic, .array, .cj])
        XCTAssertTrue(current.words("dayi", "imo").isEmpty)
        XCTAssertEqual(current.words("phonetic", "su3").first, "你")
        XCTAssertEqual(try fileManager.attributesOfItem(atPath: profile.path)[.systemFileNumber] as? NSNumber, number)
        XCTAssertTrue(fileManager.contentsEqual(atPath: base.path, andPath: profile.path))
    }

    func testDayiReadOnlyAndSecureTyping() throws {
        try XCTSkipUnless(model.availableInputMethods.contains(.dayi), "Requires a seed with Dayi")
        let readOnly = try Model(file: database, readOnly: true)
        var smart = options
        smart.selection = .smart
        let doc = Document(model: readOnly, next: nil, options: smart) { _ in XCTFail("Private Dayi learned") }
        let client = FakeClient()
        client.allowsContext = false
        send("rb1 ", to: doc, client: client)
        XCTAssertTrue(doc.handle(.down, client: client))
        let page = try XCTUnwrap(doc.page)
        XCTAssertEqual(page.words.prefix(3), ["引", "弗", "弔"])
        send("'", to: doc, client: client)
        XCTAssertTrue(doc.handle(.enter, client: client))
        XCTAssertEqual(client.text, "弗")
        client.isSecure = true
        XCTAssertFalse(doc.handle(.character("6"), client: client))
    }
}

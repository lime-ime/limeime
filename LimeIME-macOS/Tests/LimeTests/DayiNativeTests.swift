import AppKit
import Carbon
import XCTest
@testable import LimeMacCore
@testable import LIME

final class DayiNativeTests: Fixture {
    private let physical = [kVK_ANSI_Grave, kVK_ANSI_Quote, kVK_ANSI_LeftBracket,
                            kVK_ANSI_RightBracket, kVK_ANSI_Minus, kVK_ANSI_Backslash]
    private func event(_ code: Int, flags: NSEvent.ModifierFlags = [], repeatKey: Bool = false) throws -> NSEvent {
        // Deliberately unrelated text ensures that the physical position wins.
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: 0, context: nil, characters: "x", charactersIgnoringModifiers: "x",
            isARepeat: repeatKey, keyCode: UInt16(code)))
    }

    private func press(_ code: Int, _ doc: Document, _ client: Client) throws {
        let key = try XCTUnwrap(LimeInputController.typingKey(event(code), in: doc))
        XCTAssertTrue(doc.handle(key, client: client))
        // A held key repeats, as each other key does.
        XCTAssertEqual(LimeInputController.typingKey(try event(code, repeatKey: true), in: doc), key)
    }

    func testPhysicalEventsAndAdapterMatrix() throws {
        let reader = try Model(file: database)
        XCTAssertEqual(reader.availableInputMethods, [.phonetic, .array, .cj, .dayi])
        for mode in [SelectionMode.manual, .smart] {
            for symbols in [false, true] {
                var options = Options()
                options.method = .dayi
                options.selection = mode
                options.dayi.addressSymbols = symbols
                let output = symbols ? "：，。？、；" : "巷號路街鄉鎮"
                for prefix in ["", "123"] {
                    for bundle in ["com.apple.TextEdit", "org.example.TableOnly"] {
                        let host = TestHost()
                        host.bundle = bundle
                        host.text = prefix
                        let client = host.makeClient()
                        let doc = Document(model: reader, next: nil, options: options) { _ in XCTFail("An address key stores nothing") }
                        for code in physical { try press(code, doc, client) }
                        XCTAssertEqual(host.attempts, output.map(String.init))
                        XCTAssertEqual(host.text, prefix + output)
                        XCTAssertFalse(doc.active)
                        XCTAssertTrue(host.marked.isEmpty)
                        _ = doc.finish(client)
                        _ = doc.finish(client)
                        XCTAssertEqual(host.attempts.count, 6)
                        print("DAYI", mode.rawValue, symbols, bundle, host.text, host.attempts.count)
                    }
                }
                let host = TestHost()
                let client = host.makeClient()
                let doc = Document(model: reader, next: nil, options: options)
                host.secure = true
                XCTAssertFalse(doc.handle(.dayiAddress(.quote), client: client))
                XCTAssertTrue(host.attempts.isEmpty)
                host.secure = false
                for code in physical {
                    for flags in [NSEvent.ModifierFlags.shift, .function, .control, .option, .command] {
                        if case .dayiAddress = LimeInputController.typingKey(try event(code, flags: flags), in: doc) {
                            XCTFail("Modified position should not be a direct command")
                        }
                    }
                }
                for char in "o8" { XCTAssertTrue(doc.handle(.character(char), client: client)) }
                XCTAssertTrue(doc.handle(.space, client: client))
                XCTAssertTrue(doc.handle(.space, client: client))
                XCTAssertEqual(host.text, "只")
                for char in "123" { XCTAssertTrue(doc.handle(.character(char), client: client)) }
                try press(physical[0], doc, client)
                XCTAssertEqual(host.text, "只" + output.prefix(1))
                XCTAssertTrue(host.marked.isEmpty)
            }
        }
    }

    func testPhysicalSelectorsTakePriorityIncludingSmartCorrections() throws {
        let reader = try Model(file: database)
        let order = reader.words("dayi", "6")
        XCTAssertGreaterThanOrEqual(order.count, physical.count)
        for mode in [SelectionMode.manual, .smart] {
            for symbols in [false, true] {
                for index in 1..<physical.count {
                    var options = Options()
                    options.method = .dayi
                    options.selection = mode
                    options.dayi.addressSymbols = symbols
                    let host = TestHost()
                    let client = host.makeClient()
                    let doc = Document(model: reader, next: nil, options: options)
                    XCTAssertTrue(doc.handle(.character("6"), client: client))
                    XCTAssertTrue(doc.handle(.space, client: client))
                    if mode == .smart { XCTAssertTrue(doc.handle(.down, client: client)) }
                    let page = try XCTUnwrap(doc.page)
                    XCTAssertEqual(Array(page.words.prefix(order.count)), order)
                    XCTAssertEqual(page.keys[index], DayiAddressKey.allCases[index].rawValue)
                    try press(physical[index], doc, client)
                    if mode == .smart { XCTAssertTrue(doc.handle(.enter, client: client)) }
                    XCTAssertEqual(host.attempts, [order[index]])
                }
            }
        }
    }

    func testSwitchAndReload() throws {
        let suite = "org.limeime.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let previous = Preferences.availableMethods
        defer { Preferences.availableMethods = previous }
        Preferences.availableMethods = model.availableInputMethods
        defaults.set("dayi", forKey: PreferenceKey.method)
        XCTAssertFalse(Preferences.options(from: defaults).dayi.addressSymbols)
        for symbols in [true, false] {
            defaults.set(symbols, forKey: DayiPreferences.addressSymbolsKey)
            for method in ["cj", "phonetic", "array", "dayi"] {
                defaults.set(method, forKey: PreferenceKey.method)
                let reloaded = try XCTUnwrap(UserDefaults(suiteName: suite))
                let options = Preferences.options(from: reloaded)
                XCTAssertEqual(options.method.rawValue, method)
                XCTAssertEqual(options.dayi.addressSymbols, symbols)
                let doc = Document(model: model, next: nil, options: options)
                let key = LimeInputController.typingKey(try event(physical[2]), in: doc)
                XCTAssertEqual(key, method == "dayi" ? .dayiAddress(.leftBracket) : .character("x"))
            }
        }
        Preferences.availableMethods = [.phonetic, .array, .cj]
        XCTAssertEqual(Preferences.options(from: defaults).method, .phonetic)
        XCTAssertEqual(defaults.string(forKey: PreferenceKey.method), "dayi")
    }
}

extension DayiNativeTests {
    func testEveryPositionIndependentlyAndAfterSmartText() throws {
        let reader = try Model(file: database)
        for symbols in [false, true] {
            let expected = Array(symbols ? "：，。？、；" : "巷號路街鄉鎮")
            for mode in [SelectionMode.manual, .smart] {
                var options = Options()
                options.method = .dayi
                options.selection = mode
                options.dayi.addressSymbols = symbols
                for (index, code) in physical.enumerated() {
                    let symbol = String(expected[index])
                    for prefix in ["", "123"] {
                        let host = TestHost()
                        host.text = prefix
                        let client = host.makeClient()
                        let document = Document(model: reader, next: nil, options: options)
                        try press(code, document, client)
                        XCTAssertEqual(host.attempts, [symbol])
                        XCTAssertEqual(host.text, prefix + symbol)
                        _ = document.handle(.enter, client: client)
                        _ = document.finish(client)
                        let other = Document(model: reader, next: nil, options: Options())
                        _ = other.finish(client)
                        XCTAssertEqual(host.attempts, [symbol])
                        let fresh = Document(model: reader, next: nil, options: options)
                        try press(code, fresh, client)
                        XCTAssertEqual(host.attempts, [symbol, symbol])
                        XCTAssertEqual(host.text, prefix + symbol + symbol)
                        XCTAssertTrue(host.marked.isEmpty)
                    }
                    if mode == .smart {
                        let host = TestHost()
                        let client = host.makeClient()
                        let document = Document(model: reader, next: nil, options: options)
                        for key in "o8" { XCTAssertTrue(document.handle(.character(key), client: client)) }
                        XCTAssertTrue(document.handle(.space, client: client))
                        XCTAssertEqual(host.marked, "只")
                        try press(code, document, client)
                        _ = document.finish(client)
                        XCTAssertEqual(host.attempts, ["只" + symbol])
                        XCTAssertEqual(host.text, "只" + symbol)
                        XCTAssertTrue(host.marked.isEmpty)
                    }
                }
            }
        }
    }
}

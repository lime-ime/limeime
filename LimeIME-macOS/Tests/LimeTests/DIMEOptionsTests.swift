import Carbon
import XCTest
@testable import LIME
@testable import LimeMacCore

private let shiftKey: MacTypingEvent.Modifiers = .shift
private let shiftCaps: MacTypingEvent.Modifiers = [.shift, .capsLock]

/// The key options of DIME 2, through the key adapter and the document.
final class DIMEKeyOptionTests: Fixture {
    private let client = FakeClient()

    private func document(_ method: InputMethod, _ change: (inout Options) -> Void = { _ in }) -> Document {
        client.text = ""
        client.marked = ""
        client.selection = NSRange()
        var options = Options()
        options.method = method
        options.suggestNext = false
        change(&options)
        return Document(model: model, next: nil, options: options)
    }

    /// A key as the Mac reports it: without Shift it types `base`, with Shift `symbol`.
    @discardableResult
    private func press(_ doc: Document, _ code: Int, _ base: String, _ symbol: String = "",
                       _ modifiers: MacTypingEvent.Modifiers = []) -> Bool {
        let characters = modifiers.contains(.shift) && !symbol.isEmpty ? symbol : base
        let key = MacTypingEvent.key(code: UInt16(code), characters: characters, modifiers: modifiers,
                                     options: doc.options, suggestions: doc.page?.suggestions == true)
        let shifted = MacTypingEvent.shifted(code: UInt16(code), unshifted: base, characters: characters,
                                             modifiers: modifiers)
        return doc.handle(key, shifted: shifted, client: client)
    }

    /// What the application shows after one key with Shift: LIME's text, or the typed symbol.
    private func output(_ doc: Document, _ code: Int, _ base: String, _ symbol: String,
                        _ modifiers: MacTypingEvent.Modifiers) -> String {
        client.text = ""
        return press(doc, code, base, symbol, modifiers) ? client.text : symbol
    }

    private func type(_ doc: Document, _ text: String) {
        for character in text { _ = doc.handle(.character(character), client: client) }
    }

    @discardableResult
    private func keypad(_ doc: Document, _ code: Int, shift: Bool = false) -> Bool {
        press(doc, code, "", "", shift ? shiftKey : [])
    }

    func testShiftSymbolValues() {
        let expected: [(ShiftPunctuationMode, String, String)] = [
            (.capsOffBase, ";", ":"), (.capsOffShifted, ":", ";"), (.alwaysShifted, ":", ":")
        ]
        for (mode, off, on) in expected {
            let doc = document(.dayi) { $0.shiftPunctuation = mode }
            XCTAssertEqual(output(doc, kVK_ANSI_Semicolon, ";", ":", shiftKey), off, mode.title)
            XCTAssertEqual(output(doc, kVK_ANSI_Semicolon, ";", ":", shiftCaps), on, mode.title)
        }
    }

    func testShiftDigitValues() {
        let expected: [(ShiftDigitMode, String, String)] = [
            (.capsOffSymbol, "!", "1"), (.capsOffDigit, "1", "!"), (.alwaysSymbol, "!", "!")
        ]
        for (mode, off, on) in expected {
            let doc = document(.dayi) { $0.shiftDigit = mode }
            XCTAssertEqual(output(doc, kVK_ANSI_1, "1", "!", shiftKey), off, mode.title)
            XCTAssertEqual(output(doc, kVK_ANSI_1, "1", "!", shiftCaps), on, mode.title)
        }
    }

    func testShiftChangesOnlyCodeKeys() {
        let cj = document(.cj) { $0.shiftDigit = .capsOffDigit }
        XCTAssertEqual(output(cj, kVK_ANSI_Semicolon, ";", ":", shiftKey), ":")
        XCTAssertEqual(output(cj, kVK_ANSI_1, "1", "!", shiftKey), "!")
        XCTAssertEqual(output(document(.array), kVK_ANSI_Semicolon, ";", ":", shiftKey), ";")
        let off = document(.phonetic) { $0.phoneticPunctuation = false }
        XCTAssertEqual(output(off, kVK_ANSI_Semicolon, ";", ":", shiftKey), ";")
        let on = document(.phonetic)
        press(on, kVK_ANSI_Semicolon, ";", ":", shiftKey)
        XCTAssertNotEqual(client.text + client.marked, ";")
    }

    func testShiftKeepsAnOpenCodeAndAWildcard() {
        let composing = document(.dayi)
        type(composing, "a")
        press(composing, kVK_ANSI_Semicolon, ";", ":", shiftKey)
        XCTAssertEqual(composing.code, "a")
        XCTAssertEqual(client.text, "")
        XCTAssertEqual(output(document(.dayi), kVK_ANSI_8, "8", "*", shiftKey), "*")
        let digit = document(.dayi) { $0.shiftDigit = .capsOffDigit }
        XCTAssertEqual(output(digit, kVK_ANSI_8, "8", "*", shiftKey), "8")
    }

    func testFullWidthWidensWhatTheCompositionDoesNotTake() {
        let doc = document(.cj)
        doc.fullWidth = true
        XCTAssertTrue(doc.handle(.space, client: client))
        XCTAssertEqual(client.text, "　")
        XCTAssertTrue(press(doc, kVK_ANSI_1, "1"))
        XCTAssertTrue(press(doc, kVK_ANSI_Keypad5, ""))
        XCTAssertEqual(client.text, "　１５")
        type(doc, "a")
        XCTAssertEqual(doc.code, "a")

        let shifted = document(.dayi)
        shifted.fullWidth = true
        press(shifted, kVK_ANSI_Semicolon, ";", ":", shiftKey)
        XCTAssertEqual(client.text, "；")

        let two = document(.dayi) { $0.dayiTwoCode = true }
        two.fullWidth = true
        XCTAssertTrue(two.handle(.space, client: client))
        XCTAssertEqual(client.text, "　")
    }

    func testPasswordFieldTakesNothing() {
        client.isSecure = true
        let doc = document(.dayi) { $0.numericKeypad = .codeKeys }
        doc.fullWidth = true
        XCTAssertFalse(doc.handle(.space, client: client))
        XCTAssertFalse(keypad(doc, kVK_ANSI_Keypad1))
        XCTAssertFalse(press(doc, kVK_ANSI_Semicolon, ";", ":", shiftKey))
        XCTAssertEqual(client.text + doc.code, "")
        client.isSecure = false
    }

    func test行列30打字時同步組字() throws {
        let converted = model.array(",,")
        XCTAssertFalse(converted.isEmpty)
        // DIME 2 has no such option for 行列30: it lists with each stored value.
        for selection: SelectionMode in [.manual, .preselect, .smart] {
            for key: Key in [.space, .enter] {
                let listed = document(.array) { $0.selection = selection }
                type(listed, ",,")
                let words = try XCTUnwrap(listed.page).words
                let off = document(.array) { $0.selection = selection; $0.composeWhileTyping = false }
                type(off, ",,")
                XCTAssertEqual(off.page?.words, words, selection.title)
                if selection == .smart { continue }
                XCTAssertTrue(off.handle(key, client: client))
                XCTAssertEqual(off.page?.words ?? [client.text], converted)
            }
        }
    }

    func testKeypadNumbers() throws {
        let idle = document(.cj)
        XCTAssertFalse(keypad(idle, kVK_ANSI_Keypad1))

        type(idle, "a")
        XCTAssertTrue(keypad(idle, kVK_ANSI_KeypadPlus))
        XCTAssertEqual(idle.code, "a")

        let list = document(.dayi)
        type(list, "at")
        _ = list.handle(.space, client: client)
        var words = try XCTUnwrap(list.page).words
        XCTAssertTrue(keypad(list, kVK_ANSI_Keypad0))
        XCTAssertEqual(client.text, words[0])
        client.text = ""
        type(list, "at")
        _ = list.handle(.space, client: client)
        words = try XCTUnwrap(list.page).words
        XCTAssertTrue(keypad(list, kVK_ANSI_Keypad1))
        XCTAssertEqual(client.text, words[1])

        let next = document(.cj)
        next.suggest(["候", "選"], revision: next.revision)
        XCTAssertTrue(keypad(next, kVK_ANSI_Keypad2))
        XCTAssertEqual(client.text, "選")

        let smart = document(.cj) { $0.selection = .smart }
        type(smart, "a")
        _ = smart.handle(.space, client: client)
        let text = client.marked
        XCTAssertFalse(text.isEmpty)
        XCTAssertFalse(keypad(smart, kVK_ANSI_Keypad1))
        XCTAssertEqual(client.text, text)
    }

    func testKeypadCodeKeys() {
        let doc = document(.dayi) { $0.numericKeypad = .codeKeys }
        XCTAssertTrue(keypad(doc, kVK_ANSI_Keypad1))
        XCTAssertTrue(keypad(doc, kVK_ANSI_Keypad2))
        XCTAssertEqual(doc.code, "12")

        let address = document(.dayi) { $0.numericKeypad = .codeKeys }
        XCTAssertTrue(keypad(address, kVK_ANSI_KeypadMinus))
        XCTAssertEqual(client.text, "鄉")
        XCTAssertFalse(keypad(document(.dayi), kVK_ANSI_KeypadMinus))
    }

    func testOnlyTheKeypadTypesCodes() {
        let third: (inout Options) -> Void = { $0.numericKeypad = .codeKeysOnlyWhileComposing }
        for method: InputMethod in [.dayi, .cj, .array, .phonetic] {
            let idle = document(method, third)
            XCTAssertFalse(press(idle, kVK_ANSI_A, "a"), method.title)
            XCTAssertEqual(idle.code, "", method.title)
        }
        let doc = document(.dayi, third)
        XCTAssertTrue(keypad(doc, kVK_ANSI_Keypad1))
        XCTAssertTrue(press(doc, kVK_ANSI_A, "a"))
        XCTAssertEqual(doc.code, "1")

        let array = document(.array, third)
        XCTAssertTrue(press(array, kVK_ANSI_W, "w"))
        XCTAssertEqual(array.code, "w")

        let next = document(.dayi, third)
        next.suggest(["候"], revision: next.revision)
        XCTAssertTrue(keypad(next, kVK_ANSI_Keypad1, shift: true))
        XCTAssertEqual(client.text, "候")
        let unshifted = document(.dayi, third)
        unshifted.suggest(["候"], revision: unshifted.revision)
        XCTAssertTrue(keypad(unshifted, kVK_ANSI_Keypad1))
        XCTAssertEqual(unshifted.code, "1")
    }

    func testTwoCodeModeIgnoresTheKeyOptions() {
        for mode in NumericKeypadMode.allCases {
            let doc = document(.dayi) {
                $0.dayiTwoCode = true
                $0.numericKeypad = mode
                $0.shiftDigit = .capsOffDigit
            }
            // lime-core gives an idle keypad digit to the application, and a main digit is a code key.
            XCTAssertFalse(keypad(doc, kVK_ANSI_Keypad1), mode.title)
            XCTAssertEqual(client.marked, "", mode.title)
            XCTAssertTrue(press(doc, kVK_ANSI_1, "1"), mode.title)
            XCTAssertEqual(client.marked, "言", mode.title)
            doc.discard()
            client.text = ""
            press(doc, kVK_ANSI_1, "1", "!", shiftKey)
            XCTAssertNotEqual(client.text, "1", mode.title)
        }
    }

    func testEachMethodStoresItsOwnValues() throws {
        let suite = "org.limeime.tests.dime." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for method in InputMethod.allCases {
            let options = Preferences.options(from: defaults, for: method)
            XCTAssertEqual(options.numericKeypad, .numbers)
            XCTAssertEqual(options.shiftDigit, .capsOffSymbol)
            XCTAssertEqual(options.shiftPunctuation, .capsOffBase)
            XCTAssertEqual(options.fullHalf, .halfWidth)
            XCTAssertEqual(options.defaultInput, .chinese)
        }
        for name in ["numericKeypadMode", "shiftEnglishDigitMode", "shiftEnglishPunctuationMode",
                     "doubleSingleByteMode", "defaultInputMode"] {
            defaults.set(name == "doubleSingleByteMode" ? 2 : 1, forKey: name + "-dayi")
        }
        let dayi = Preferences.options(from: defaults, for: .dayi)
        XCTAssertEqual(dayi.numericKeypad, .codeKeys)
        XCTAssertEqual(dayi.shiftDigit, .capsOffDigit)
        XCTAssertEqual(dayi.shiftPunctuation, .capsOffShifted)
        XCTAssertEqual(dayi.fullHalf, .fullWidth)
        XCTAssertEqual(dayi.defaultInput, .english)
        XCTAssertEqual(Preferences.options(from: defaults, for: .cj).numericKeypad, .numbers)
    }
}

/// The same options through the running controller, which uses the standard defaults.
final class DIMEControllerOptionTests: Fixture {
    private let host = TestHost()
    private var controller: LimeInputController!
    private var saved: [String: Any?] = [:]
    private var available: [InputMethod] = []
    private let queue = DispatchQueue(label: "org.limeime.tests.dimeoptions")
    private let keys = ["method", "smart"] + ["numericKeypadMode", "shiftEnglishDigitMode",
        "shiftEnglishPunctuationMode", "doubleSingleByteMode", "defaultInputMode", "selectionMode", "dayiTwoCode"]
        .flatMap { name in [name] + InputMethod.allCases.map { name + "-" + $0.rawValue } }

    override func setUpWithError() throws {
        try super.setUpWithError()
        available = Preferences.availableMethods
        for key in keys {
            saved[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
        }
        UserDefaults.standard.set("cj", forKey: "method")
        LimeInputController.resetModes()
        let seed = folder.appendingPathComponent("seed.db")
        try FileManager.default.copyItem(at: database, to: seed)
        LimeInputController.load(seed: seed, directory: folder, queue: queue, failed: { XCTFail("not prepared") })
        let limit = Date().addingTimeInterval(20)
        while LimeInputController.database == nil || LimeInputController.preparing, Date() < limit {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        controller = LimeInputController()
    }

    override func tearDownWithError() throws {
        controller.commitComposition(host)
        controller = nil
        queue.sync {}
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        for key in keys { UserDefaults.standard.set(saved[key] ?? nil, forKey: key) }
        Preferences.availableMethods = available
        LimeInputController.database = nil
        LimeInputController.seed = nil
        LimeInputController.resetModes()
        try super.tearDownWithError()
    }

    private func press(_ code: Int, _ characters: String, _ flags: NSEvent.ModifierFlags = []) throws -> Bool {
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: 0, windowNumber: 0, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(code)))
        return controller.handle(event, client: host)
    }

    private func letter() throws -> Bool { try press(kVK_ANSI_A, "a") }

    func testAnApplicationStartsWithTheDefaultAndKeepsItsMode() throws {
        UserDefaults.standard.set(1, forKey: "defaultInputMode-cj")
        XCTAssertFalse(try letter())
        XCTAssertTrue(try press(kVK_Space, " ", [.control])) // 中文模式
        XCTAssertTrue(try letter())
        controller.commitComposition(host)

        host.bundle = "com.apple.Notes"
        XCTAssertFalse(try letter())
        host.bundle = "com.apple.TextEdit"
        XCTAssertTrue(try letter())
    }

    func testAChangeOfTheMethodStartsWithItsDefault() throws {
        Preferences.availableMethods = [.cj, .dayi]
        UserDefaults.standard.set(1, forKey: "defaultInputMode-dayi")
        XCTAssertTrue(try letter())
        XCTAssertTrue(try press(kVK_Space, " ", [.control, .shift])) // 大易
        XCTAssertFalse(try letter())
    }

    /// The 輸入法 picker of the settings window writes only the preference.
    func testAChangeOfTheMethodInTheSettingsStartsWithItsDefault() throws {
        UserDefaults.standard.set(1, forKey: "defaultInputMode-cj")
        UserDefaults.standard.set("phonetic", forKey: "method")
        XCTAssertTrue(try letter())
        controller.commitComposition(host)
        UserDefaults.standard.set("cj", forKey: "method")
        XCTAssertFalse(try letter(), "倉頡 starts in 英數模式")
        // Its mode stays until the next change of the method.
        XCTAssertTrue(try press(kVK_Space, " ", [.control]))
        XCTAssertTrue(try letter())
        controller.commitComposition(host)
        XCTAssertTrue(try letter())
        controller.commitComposition(host)
        // Back to a method whose default is 中文模式.
        XCTAssertTrue(try press(kVK_Space, " ", [.control]))
        UserDefaults.standard.set("phonetic", forKey: "method")
        XCTAssertTrue(try letter())
    }

    func testTheWidthBelongsToOneApplication() throws {
        UserDefaults.standard.set(0, forKey: "doubleSingleByteMode-cj")
        XCTAssertTrue(try press(kVK_Space, " ", [.shift])) // 全形 in TextEdit
        host.bundle = "com.apple.Notes"
        XCTAssertTrue(try press(kVK_Space, " ", [.control])) // 英數模式 of Notes
        XCTAssertFalse(try letter(), "Notes is still 半形")
        host.bundle = "com.apple.TextEdit"
        XCTAssertTrue(try press(kVK_Space, " "))
        XCTAssertEqual(host.text, "　", "TextEdit is still 全形")
    }

    func testShiftSpaceChangesTheWidth() throws {
        XCTAssertFalse(try press(kVK_Space, " ", [.shift])) // 半型: the application has its space.
        UserDefaults.standard.set(0, forKey: "doubleSingleByteMode-cj")
        XCTAssertTrue(try letter())
        XCTAssertTrue(try press(kVK_Space, " ", [.shift]))
        XCTAssertEqual(host.text + host.marked, "") // The open code is dropped.
        XCTAssertTrue(try press(kVK_Space, " "))
        XCTAssertEqual(host.text, "　")
        XCTAssertTrue(try press(kVK_Space, " ", [.control])) // 英數模式
        XCTAssertTrue(try letter())
        XCTAssertEqual(host.text, "　ａ")
        XCTAssertTrue(try press(kVK_Space, " ", [.shift]))
        XCTAssertFalse(try letter())
    }

    func testShiftSymbolIsForChineseModeOnly() throws {
        UserDefaults.standard.set("dayi", forKey: "method")
        XCTAssertTrue(try press(kVK_ANSI_Semicolon, ":", [.shift]))
        XCTAssertEqual(host.text, ";")
        XCTAssertTrue(try press(kVK_Space, " ", [.control])) // 英數模式
        XCTAssertFalse(try press(kVK_ANSI_Semicolon, ":", [.shift]))
    }

    func testAKeypadKeyWithAnOpenCode() throws {
        XCTAssertTrue(try letter())
        let marked = host.marked
        XCTAssertTrue(try press(kVK_ANSI_Keypad2, "2", [.numericPad]))
        XCTAssertEqual(host.marked, marked)
        XCTAssertEqual(host.text, "")
    }

    func testAPasswordFieldKeepsEveryKey() throws {
        let system = LimeInputController.secureInput
        defer { LimeInputController.secureInput = system }
        LimeInputController.secureInput = { true }
        UserDefaults.standard.set(0, forKey: "doubleSingleByteMode-cj")
        XCTAssertFalse(try press(kVK_Space, " ", [.shift]))
        XCTAssertFalse(try press(kVK_ANSI_Keypad2, "2", [.numericPad]))
        XCTAssertEqual(host.text + host.marked, "")
    }
}

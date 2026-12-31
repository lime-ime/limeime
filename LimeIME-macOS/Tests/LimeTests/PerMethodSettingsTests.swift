import XCTest
import AppKit
import Carbon
@testable import LIME
@testable import LimeMacCore

/// The keys are written out, so these tests also build without per-method settings, and fail there.
private let shared = ["selectionMode", "horizontalCandidates", "simplifiedOutput", "englishShortcut"]
private let methods = ["phonetic", "array", "cj", "dayi"]

final class PerMethodSettingsTests: XCTestCase {
    private let suite = "org.limeime.tests.permethod." + UUID().uuidString
    private var defaults: UserDefaults!
    private var available: [InputMethod] = []

    override func setUpWithError() throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        available = Preferences.availableMethods
        Preferences.availableMethods = InputMethod.allCases
    }

    override func tearDown() {
        Preferences.availableMethods = available
        defaults.removePersistentDomain(forName: suite)
    }

    private func options(_ method: String) -> Options {
        defaults.set(method, forKey: "method")
        return Preferences.options(from: defaults)
    }

    func testEachMethodKeepsItsOwnValues() {
        let modes: [SelectionMode] = [.manual, .preselect, .smart, .preselect]
        for (index, method) in methods.enumerated() {
            defaults.set(modes[index].rawValue, forKey: "selectionMode-" + method)
            defaults.set(index % 2 == 0, forKey: "horizontalCandidates-" + method)
            defaults.set(index % 2 == 1, forKey: "simplifiedOutput-" + method)
        }
        for (index, method) in methods.enumerated() {
            let value = options(method)
            XCTAssertEqual(value.selection, modes[index], method)
            XCTAssertEqual(value.horizontal, index % 2 == 0, method)
            XCTAssertEqual(value.simplified, index % 2 == 1, method)
        }
    }

    /// DIME 2 has the same defaults for every method: 手動選字, 橫向排列, 不轉換, Ext-A, 地址 words.
    func testAMethodWithoutValuesHasTheDefaultsOfDIME2() {
        defaults.set("smart", forKey: "selectionMode-array")
        defaults.set(false, forKey: "horizontalCandidates-array")
        defaults.set(true, forKey: "simplifiedOutput-array")
        XCTAssertEqual(options("array").selection, .smart)
        XCTAssertFalse(options("array").horizontal)
        XCTAssertTrue(options("array").simplified)
        for method in methods where method != "array" {
            let value = options(method)
            XCTAssertEqual(value.selection, .manual, method)
            XCTAssertTrue(value.horizontal, method)
            XCTAssertFalse(value.simplified, method)
            XCTAssertEqual(value.arrayScope, .extA, method)
            XCTAssertFalse(value.dayi.addressSymbols, method)
        }
    }

    func testTheOldValuesReachEveryMethodAndAreKept() {
        defaults.set("preselect", forKey: "selectionMode")
        defaults.set(false, forKey: "horizontalCandidates")
        defaults.set(true, forKey: "simplifiedOutput")
        for method in methods {
            let value = options(method)
            XCTAssertEqual(value.selection, .preselect, method)
            XCTAssertFalse(value.horizontal, method)
            XCTAssertTrue(value.simplified, method)
        }
        // A stored false of one method is a value, not a missing one.
        defaults.set(false, forKey: "simplifiedOutput-cj")
        defaults.set(true, forKey: "horizontalCandidates-cj")
        XCTAssertFalse(options("cj").simplified)
        XCTAssertTrue(options("cj").horizontal)
        XCTAssertTrue(options("phonetic").simplified)
        XCTAssertFalse(options("phonetic").horizontal)
        XCTAssertEqual(defaults.object(forKey: "simplifiedOutput") as? Bool, true)
        XCTAssertEqual(defaults.object(forKey: "horizontalCandidates") as? Bool, false)
    }

    /// Some values of a method are written and the others not yet.
    func testAPartlyWrittenMethodKeepsTheRestOfTheOldValues() {
        defaults.set(true, forKey: "smart")
        defaults.set(false, forKey: "horizontalCandidates")
        XCTAssertEqual(options("dayi").selection, .smart)
        defaults.set("manual", forKey: "selectionMode-dayi")
        XCTAssertEqual(options("dayi").selection, .manual)
        XCTAssertFalse(options("dayi").horizontal)
        XCTAssertEqual(options("array").selection, .smart)
        XCTAssertNil(defaults.object(forKey: "horizontalCandidates-dayi"))
    }
}

/// The running controller. It uses the standard defaults, which are restored.
final class PerMethodControllerTests: Fixture {
    private let host = TestHost()
    private var controller: LimeInputController!
    private var saved: [String: Any?] = [:]
    private var available: [InputMethod] = []
    private let queue = DispatchQueue(label: "org.limeime.tests.permethod")
    private let keys = ["method", "smart"] + shared + shared.flatMap { name in methods.map { name + "-" + $0 } }

    override func setUpWithError() throws {
        try super.setUpWithError()
        available = Preferences.availableMethods
        for key in keys {
            saved[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
        }
        UserDefaults.standard.set("phonetic", forKey: "method")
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
        try super.tearDownWithError()
    }

    /// The menu action of 繁轉簡 asks InputMethodKit for the application, which a test cannot provide.
    /// Its shortcut Control-Shift-Backslash runs the same change.
    private func toggle(_ title: String) throws {
        if title == "繁轉簡" {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: [.control, .shift], timestamp: 0, windowNumber: 0, context: nil, characters: "|",
                charactersIgnoringModifiers: "\\", isARepeat: false, keyCode: UInt16(kVK_ANSI_Backslash)))
            XCTAssertTrue(controller.handle(event, client: host))
            return
        }
        let item = try XCTUnwrap(controller.menu().item(withTitle: title))
        controller.perform(try XCTUnwrap(item.action), with: item)
    }

    private func state(_ title: String) throws -> NSControl.StateValue {
        try XCTUnwrap(controller.menu().item(withTitle: title)).state
    }

    func testTheMenuChangesOnlyTheChosenMethod() throws {
        Preferences.availableMethods = InputMethod.allCases
        for title in ["繁轉簡", "智慧選字"] {
            try toggle(title)
            XCTAssertEqual(try state(title), .on)
            UserDefaults.standard.set("array", forKey: "method")
            XCTAssertEqual(try state(title), .off)
            UserDefaults.standard.set("phonetic", forKey: "method")
        }
        XCTAssertEqual(UserDefaults.standard.object(forKey: "simplifiedOutput-phonetic") as? Bool, true)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "selectionMode-phonetic"), "smart")
        XCTAssertNil(UserDefaults.standard.object(forKey: "simplifiedOutput-array"))
        XCTAssertNil(UserDefaults.standard.object(forKey: "simplifiedOutput"))
        XCTAssertNil(UserDefaults.standard.object(forKey: "selectionMode"))
    }

    func testAShiftShortcutOfOneMethodIsItsOwnAndStillObserved() {
        Preferences.availableMethods = InputMethod.allCases
        UserDefaults.standard.set("leftShift", forKey: "englishShortcut-array")
        XCTAssertEqual(Preferences.englishShortcut, .system)
        XCTAssertNotEqual(controller.recognizedEvents(host) & Int(NSEvent.EventTypeMask.flagsChanged.rawValue), 0)
        UserDefaults.standard.set("array", forKey: "method")
        XCTAssertEqual(Preferences.englishShortcut, .leftShift)
    }

    /// The next key uses a value that changed while the keyboard runs.
    func testAChangeOfTheChosenMethodAppliesAtTheNextKey() throws {
        let seed = folder.appendingPathComponent("seed.db")
        try FileManager.default.copyItem(at: database, to: seed)
        LimeInputController.load(seed: seed, directory: folder, queue: queue, failed: { XCTFail("not prepared") })
        let limit = Date().addingTimeInterval(20)
        while LimeInputController.database == nil || LimeInputController.preparing, Date() < limit {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        func type() throws {
            for (code, text) in [(kVK_ANSI_S, "s"), (kVK_ANSI_U, "u"), (kVK_ANSI_3, "3")] {
                let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: 0, windowNumber: 0, context: nil, characters: text,
                    charactersIgnoringModifiers: text, isARepeat: false, keyCode: UInt16(code)))
                XCTAssertTrue(controller.handle(event, client: host))
            }
        }
        // Another method's value changes nothing here: 手動選字 shows the list and marks the reading.
        UserDefaults.standard.set("smart", forKey: "selectionMode-array")
        try type()
        XCTAssertNotEqual(host.marked, "你")
        controller.commitComposition(host)
        host.text = ""
        host.marked = ""
        // 智慧選字 keeps the word in the marked text.
        UserDefaults.standard.set("smart", forKey: "selectionMode-phonetic")
        try type()
        XCTAssertEqual(host.marked, "你")
        XCTAssertEqual(host.text, "")
    }
}

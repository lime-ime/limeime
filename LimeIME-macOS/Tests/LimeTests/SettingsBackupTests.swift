import XCTest
import LimeIME
@testable import LIME
@testable import LimeMacCore

/// Item 206, part 2: the settings of the Mac in preferences/lime_prefs.json.
final class SettingsBackupTests: XCTestCase {
    private var suites: [String] = []
    private var available: [InputMethod] = []

    override func setUp() {
        available = Preferences.availableMethods
        Preferences.availableMethods = InputMethod.allCases
    }

    override func tearDown() {
        suites.forEach { UserDefaults.standard.removePersistentDomain(forName: $0) }
        Preferences.availableMethods = available
    }

    private func defaults() throws -> UserDefaults {
        let name = "org.limeime.tests.backup." + UUID().uuidString
        suites.append(name)
        return try XCTUnwrap(UserDefaults(suiteName: name))
    }

    /// No value is a default.
    private func changed() throws -> UserDefaults {
        let result = try defaults()
        for method in InputMethod.allCases {
            func set(_ value: Any, _ key: String) { result.set(value, forKey: Preferences.key(key, method)) }
            set("preselect", PreferenceKey.selection)
            set(false, PreferenceKey.horizontal)
            set(true, PreferenceKey.simplified)
            set(false, PreferenceKey.suggestNext)
            set(false, PreferenceKey.arrowPages)
            set(method != .phonetic, PreferenceKey.spaceAsPageDown)
            set(3, PreferenceKey.smartLength)
            set(method != .array, PreferenceKey.composeWhileTyping)
            set(false, PreferenceKey.clearOnError)
            set(2, PreferenceKey.shiftDigit)
            set(1, PreferenceKey.shiftPunctuation)
            set(2, PreferenceKey.fullHalf)
            set(1, PreferenceKey.defaultInput)
            set(2, PreferenceKey.numericKeypad)
            set("leftShift", PreferenceKey.englishShortcut)
            set(method == .phonetic ? "cj" : "phonetic", PreferenceKey.reverseLookup)
            set(3, PreferenceKey.colorMode)
            set(0x112233, PreferenceKey.color(.item))
            set("Menlo-BoldItalic", PreferenceKey.fontName)
            set(21.0, PreferenceKey.fontSize)
            for key in ["doBeep", "doBeepNotify", "showNotifyDesktop"] { set(false, key) }
            for key in ["doBeepOnCandi", "emojiCandidate"] { set(true, key) }
        }
        func set(_ value: Any, _ key: String, _ method: InputMethod) { result.set(value, forKey: Preferences.key(key, method)) }
        set(false, PreferenceKey.phoneticPunctuation, .phonetic)
        set(1, PreferenceKey.phoneticKeyboard, .phonetic)
        set(1, PreferenceKey.charsetScope, .phonetic)
        set(1, PreferenceKey.charsetScope, .cj)
        set(1, PreferenceKey.charsetScope, .dayi)
        set(9, PreferenceKey.maxCodes, .cj)
        set(8, PreferenceKey.maxCodes, .dayi)
        set(true, PreferenceKey.arraySpecialOnly, .array)
        set(false, PreferenceKey.arraySpecialHint, .array)
        set(true, PreferenceKey.fourCodeCommit, .array)
        set(true, PreferenceKey.dayiTwoCode, .dayi)
        set(false, PreferenceKey.dayiTwoCodeLiveList, .dayi)
        result.set(5, forKey: PreferenceKey.arrayExtensions)
        result.set(true, forKey: DayiPreferences.addressSymbolsKey)
        return result
    }

    private func object(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testTheDataLayerGetsTheSettingsOfTheInputMethod() throws {
        SettingsBackup.register()
        let data = try XCTUnwrap(MacPreferenceBackup.write)(try changed())
        XCTAssertNotNil(try object(data)["methods"])
        XCTAssertTrue(try XCTUnwrap(MacPreferenceBackup.read)(data, try defaults()))
    }

    func testEverySettingComesBackOnAnotherMac() throws {
        let old = try changed(), new = try defaults()
        XCTAssertTrue(try SettingsBackup.restore(try SettingsBackup.manifest(from: old), into: new))
        for method in InputMethod.allCases {
            XCTAssertEqual(Preferences.options(from: new, for: method), Preferences.options(from: old, for: method), method.rawValue)
            XCTAssertEqual(Preferences.candidateStyle(from: new, for: method),
                           Preferences.candidateStyle(from: old, for: method), method.rawValue)
            XCTAssertEqual(Preferences.englishShortcut(from: new, for: method), .leftShift)
        }
    }

    func testTheBackupSaysMacosAndHasTheNamesAndNumbersOfDime() throws {
        let root = try object(try SettingsBackup.manifest(from: try changed()))
        XCTAssertEqual(root["sourcePlatform"] as? String, "macos")
        XCTAssertEqual(root["schema"] as? Int, 1)
        let flat = try XCTUnwrap(root["preferences"] as? [String: Any])
        XCTAssertEqual(flat["han_convert_option"] as? Int, 1)
        XCTAssertEqual(flat["similiar_enable"] as? Bool, false)
        XCTAssertEqual(flat["phonetic_keyboard_type"] as? String, "et_41")
        XCTAssertEqual(flat["cj_im_reverselookup"] as? String, "phonetic")
        let methods = try XCTUnwrap(root["methods"] as? [String: [String: Any]])
        // The other tables of LIME go under their own names.
        let others = InputMethod.allCases.filter(\.followsLime).map(\.rawValue)
        XCTAssertEqual(methods.keys.sorted(), (["array", "cangjie", "dayi", "generic", "phonetic"] + others).sorted())
        let phonetic = try XCTUnwrap(methods["phonetic"])
        for (name, value) in ["PreselectCandidate": 1, "ActivatedKeyboardMode": 0, "DoubleSingleByteMode": 2,
                              "ItemColor": 0x332211, "Big5Filter": 3, "PhoneticKeyboardLayout": 1, "FontWeight": 700,
                              "FontItalic": 1, "FontSize": 21] {
            XCTAssertEqual(phonetic[name] as? Int, value, name)
        }
        XCTAssertEqual(phonetic["FontFaceName"] as? String, "Menlo")
        XCTAssertNil(phonetic["ArrayScope"])
        XCTAssertEqual(methods["array"]?["ArrayScope"] as? Int, 5)
        XCTAssertEqual(methods["dayi"]?["DayiArticleMode"] as? Int, 1)
    }

    func testTheNamesOfAPhoneApplyToEveryMethodAndAMissingNameChangesNothing() throws {
        let new = try defaults()
        new.set(2, forKey: Preferences.key(PreferenceKey.fullHalf, .cj))
        let phone = Data(#"""
        {"schema":1,"sourcePlatform":"ios","preferences":{"han_convert_option":1,"similiar_enable":false,
        "phonetic_keyboard_type":"et_41","cj_im_reverselookup":"phonetic","dayi_im_reverselookup":"boshiamy","keyboard_theme":2}}
        """#.utf8)
        XCTAssertTrue(try SettingsBackup.restore(phone, into: new))
        for method in InputMethod.allCases {
            XCTAssertTrue(Preferences.options(from: new, for: method).simplified, method.rawValue)
            XCTAssertFalse(Preferences.options(from: new, for: method).suggestNext, method.rawValue)
        }
        XCTAssertEqual(Preferences.options(from: new, for: .phonetic).phoneticKeyboard, .eten)
        XCTAssertEqual(Preferences.options(from: new, for: .cj).reverseLookup, .phonetic)
        XCTAssertNil(Preferences.options(from: new, for: .dayi).reverseLookup)
        XCTAssertEqual(Preferences.options(from: new, for: .cj).fullHalf, .fullWidth)
        XCTAssertNil(new.object(forKey: "keyboard_theme"))
    }

    func testFieldsThatTheMacDoesNotKnowComeBackInTheNextBackup() throws {
        let new = try defaults()
        let data = Data(#"""
        {"schema":1,"sourcePlatform":"ios","extra":{"a":1},"preferences":{"keyboard_theme":2},
        "methods":{"phonetic":{"NewName":3},"generic":{"MaxCodes":4},"later":{"x":1}}}
        """#.utf8)
        XCTAssertTrue(try SettingsBackup.restore(data, into: new))
        let root = try object(try SettingsBackup.manifest(from: new))
        XCTAssertEqual((root["extra"] as? [String: Int])?["a"], 1)
        XCTAssertEqual((root["preferences"] as? [String: Any])?["keyboard_theme"] as? Int, 2)
        let methods = try XCTUnwrap(root["methods"] as? [String: [String: Any]])
        XCTAssertEqual(methods["phonetic"]?["NewName"] as? Int, 3)
        XCTAssertEqual(methods["generic"]?["MaxCodes"] as? Int, 4)
        XCTAssertEqual(methods["later"]?["x"] as? Int, 1)
    }

    func testAFieldThatTheMacDoesNotKnowStaysThroughALaterRestore() throws {
        let new = try defaults()
        let dime = Data(#"""
        {"schema":1,"sourcePlatform":"windows","extra":{"a":1},"preferences":{"keyboard_theme":2},
        "methods":{"phonetic":{"NewName":3},"later":{"x":1}}}
        """#.utf8)
        let phone = Data(#"{"schema":1,"sourcePlatform":"ios","preferences":{},"methods":{"phonetic":{"Other":5}}}"#.utf8)
        XCTAssertTrue(try SettingsBackup.restore(dime, into: new))
        XCTAssertTrue(try SettingsBackup.restore(phone, into: new))
        let root = try object(try SettingsBackup.manifest(from: new))
        XCTAssertEqual((root["extra"] as? [String: Int])?["a"], 1)
        XCTAssertEqual((root["preferences"] as? [String: Any])?["keyboard_theme"] as? Int, 2)
        let methods = try XCTUnwrap(root["methods"] as? [String: [String: Any]])
        XCTAssertEqual(methods["phonetic"]?["NewName"] as? Int, 3)
        XCTAssertEqual(methods["phonetic"]?["Other"] as? Int, 5)
        XCTAssertEqual(methods["later"]?["x"] as? Int, 1)
    }

    func testAKeyboardOfAPhoneThatTheMacDoesNotHaveGoesBackUnchanged() throws {
        let new = try defaults()
        let phone = Data(#"{"schema":1,"sourcePlatform":"ios","preferences":{"phonetic_keyboard_type":"hsu"}}"#.utf8)
        XCTAssertTrue(try SettingsBackup.restore(phone, into: new))
        func written() throws -> String? {
            (try object(try SettingsBackup.manifest(from: new))["preferences"] as? [String: Any])?["phonetic_keyboard_type"] as? String
        }
        XCTAssertEqual(try written(), "hsu")
        new.set(1, forKey: Preferences.key(PreferenceKey.phoneticKeyboard, .phonetic))
        XCTAssertEqual(try written(), "et_41", "the user chose another one on the Mac")
    }

    func testAValueOfDimeThatTheMacCannotShowStaysUntilTheUserChangesIt() throws {
        let new = try defaults()
        let data = Data(#"""
        {"schema":1,"sourcePlatform":"windows","preferences":{},"methods":{"phonetic":
        {"FontFaceName":"微軟正黑體","FontWeight":700,"FontItalic":0,"PreselectCandidate":7}}}
        """#.utf8)
        XCTAssertTrue(try SettingsBackup.restore(data, into: new))
        func phonetic() throws -> [String: Any] {
            try XCTUnwrap((try object(try SettingsBackup.manifest(from: new))["methods"] as? [String: [String: Any]])?["phonetic"])
        }
        XCTAssertEqual(try phonetic()["FontFaceName"] as? String, "微軟正黑體")
        XCTAssertEqual(try phonetic()["FontWeight"] as? Int, 700)
        XCTAssertEqual(try phonetic()["PreselectCandidate"] as? Int, 7)
        new.set("Menlo-Regular", forKey: Preferences.key(PreferenceKey.fontName, .phonetic))
        XCTAssertEqual(try phonetic()["FontFaceName"] as? String, "Menlo")
        XCTAssertEqual(try phonetic()["FontWeight"] as? Int, 400)
        XCTAssertEqual(try phonetic()["PreselectCandidate"] as? Int, 7, "another setting stays")
    }

    func testValuesThatTheMacDoesNotHaveChangeNothing() throws {
        let new = try defaults()
        let data = Data(#"""
        {"schema":1,"sourcePlatform":"macos","preferences":{"han_convert_option":2,"phonetic_keyboard_type":"hsu"},
        "methods":{"phonetic":{"PreselectCandidate":7,"ColorMode":9,"FontFaceName":"No Such Font","ReverseLookup":"boshiamy",
        "MacEnglishShortcut":"nothing","FontSize":-3,"ItemColor":-1}}}
        """#.utf8)
        XCTAssertTrue(try SettingsBackup.restore(data, into: new))
        XCTAssertEqual(Preferences.options(from: new, for: .phonetic), Preferences.options(from: try defaults(), for: .phonetic))
        XCTAssertEqual(Preferences.candidateStyle(from: new, for: .phonetic),
                       Preferences.candidateStyle(from: try defaults(), for: .phonetic))
        XCTAssertFalse(try SettingsBackup.restore(Data(#"{"schema":2,"preferences":{}}"#.utf8), into: new))
    }
}

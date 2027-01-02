import Foundation
import LimeCoreC

/// The input methods of LIME. Each name is also its table. The first four are those of DIME on the Mac so far.
public enum InputMethod: String, CaseIterable {
    case phonetic, array, cj, dayi
    case cj4, cj5, scj, ecj, tricode, ez, array10, wb, hs, pinyin, custom

    public var title: String {
        switch self {
        case .phonetic: return "注音"
        case .array: return "行列"
        case .cj: return "倉頡"
        case .dayi: return "大易"
        case .cj4: return "哈哈倉頡"
        case .cj5: return "倉頡五代"
        case .scj: return "速成"
        case .ecj: return "簡易速成"
        case .tricode: return "三碼"
        case .ez: return "輕鬆"
        case .array10: return "行列10"
        case .wb: return "筆順"
        case .hs: return "華象"
        case .pinyin: return "拼音"
        case .custom: return "自建"
        }
    }
    /// The start of a learned key, as lime-core has it (phrases.rs).
    var prefix: String {
        switch self {
        case .phonetic: return ""
        case .array: return "#a/"
        case .cj: return "#c/"
        case .dayi: return "#d/"
        case .custom: return "#g/"
        default: return "#\(rawValue)/"
        }
    }
    /// DIME has none of these, so they type as LIME types them: the keys and end keys of the table.
    public var followsLime: Bool { ![.phonetic, .array, .cj, .dayi].contains(self) }
    var isCangjie: Bool { [.cj, .cj4, .cj5, .scj, .ecj].contains(self) }
}

public enum Key: Equatable {
    case character(Character), shiftedDigit(Character), dayiAddress(DayiAddressKey)
    case candidatePage(Int)
    /// A digit or another key of the numeric keypad. Return of the keypad is `enter`.
    case keypad(Character, shifted: Bool)
    /// 二碼模式 only: Tab, and ↑ or ↓ with Shift or Caps Lock.
    case tab, idleArrow
    case backspace, escape, delete, space, enter
    case left, right, up, down, home, end, pageUp, pageDown, toggleCandidates, pass
}

public struct Page {
    public let words: [String]
    public let keys: [Character]
    public let selected: Int
    public let expanded: Bool
    public let horizontal: Bool
    public let suggestions: Bool
    public let revision: UInt64
    /// From this place on, the digits of the numeric keypad label the candidates: emoji that no selection key takes.
    public var keypadFrom = Int.max
    /// A candidate list always has a selection. The next-word list has one only after the user moved in it.
    public var marked = true
    /// Space takes the highlighted candidate. It does not while Space turns the page.
    public var spaceTakes = true
    public var start: Int { selected / keys.count * keys.count }
    public var columns: Int { horizontal ? (expanded ? min(6, keys.count) : keys.count) : 1 }
    public var shortcutStart: Int { expanded ? selected / columns * columns : start }
    public var shortcutCount: Int { expanded ? columns : keys.count }
    public var range: Range<Int> {
        let size = expanded ? 5 * columns : keys.count
        let first = selected / size * size
        return first..<min(first + size, words.count)
    }
    public func enabled(_ index: Int) -> Bool { words.indices.contains(index) && words[index] != "⎔" }
}

struct Keyboard {
    let method: InputMethod
    let keys: [Character]
    let names: [Character: String]
    let endKeys: String
    let symbolKeys: String
    /// 結束鍵 of a table that DIME does not have (`limeendkey`).
    let commitKeys: String

    init(_ options: Options, model: Model) {
        method = options.method
        let table = options.table
        let selectors = model.info(table, "selkey") ?? ""
        if options.twoCode {
            // The order of the marks of lime-core, so each of these keys selects the candidate of its place.
            keys = Array("'[]-\\\"{}_|")
        } else if method == .dayi {
            keys = Array((" " + (selectors.isEmpty ? "'[]-\\\"{}_" : selectors)).prefix(10))
        } else {
            keys = Array((selectors.isEmpty ? "1234567890" : selectors).prefix(10))
        }
        endKeys = method == .phonetic ? model.info(table, "endkey") ?? "3467" : ""
        symbolKeys = method == .phonetic && options.phoneticPunctuation ? model.info("phonetic_symbol", "imkeys") ?? "" : ""
        commitKeys = method.followsLime ? model.info(table, "limeendkey") ?? "" : ""
        let stored = model.info(table, "imkeys").flatMap { $0.isEmpty ? nil : $0 }
        let fallback: () -> String = {
            switch options.method {
            case .dayi: return "1234567890qwertyuiopasdfghjkl;zxcvbnm,./"
            case .array10: return "1234567890"
            // As LIME: the digits and symbols that the codes of the table have, or for 自建 its two switches.
            case .tricode, .ez, .wb, .hs, .pinyin, .custom:
                var extra = model.codeCharacters(table)
                if options.method == .custom {
                    if options.acceptNumbers { extra.formUnion("1234567890") }
                    if options.acceptSymbols { extra.formUnion(",./;'[]-=\\`") }
                }
                let letters = "abcdefghijklmnopqrstuvwxyz"
                let others: [Character] = extra.subtracting(Set(letters + "*?")).sorted()
                return letters + String(others)
            default: return "abcdefghijklmnopqrstuvwxyz"
            }
        }
        let alphabet: String = stored ?? fallback()
        let stock: String? = method == .dayi ? "言牛目四王門田米足金石山一工糸火艸木口耳人革日土手鳥月立女虫心水鹿禾馬魚雨力舟竹"
            : method.isCangjie ? "日月金木水火土竹戈十大中一弓人心手口尸廿山女田難卜重" : nil
        let published: [String]? = model.info(table, "imkeynames").flatMap { $0.isEmpty ? nil : $0.components(separatedBy: "|") }
        let labels: [String] = published ?? (stock ?? alphabet).map { String($0) }
        var named = Dictionary(zip(alphabet, labels), uniquingKeysWith: { first, _ in first })
        // A key of the table without a name shows as itself.
        if method.followsLime { for key in alphabet where named[key] == nil { named[key] = String(key) } }
        names = named
    }

    func display(_ code: String) -> String {
        code.map { names[$0] ?? String($0) }.joined(separator: method == .array ? " " : "")
    }

    // Standard 注音 edits one initial, medial, final and tone, in that order.
    func syllable(_ code: String, adding key: Character) -> String {
        guard !code.contains("?"), key != "?" else { return code + String(key) }
        let groups = ["1qaz2wsxedcrfv5tgbyhn", "ujm", "8ik,9ol.0p;/-", endKeys]
        guard let slot = groups.firstIndex(where: { $0.contains(key) }) else { return code }
        if slot == 3, code.isEmpty { return code }
        var parts = groups.map { group in code.first { group.contains($0) }.map(String.init) ?? "" }
        if slot != 3, parts[slot] != String(key) { parts[3] = "" }
        parts[slot] = String(key)
        return parts.joined()
    }
}

public protocol TextClient: AnyObject {
    var isSecure: Bool { get }
    /// The application reports a caret that is not where the last insertion left it.
    var caretMoved: Bool { get }
    /// The text before the caret, or nil if the application cannot report it.
    var precedingText: String? { get }
    func forgetCaret()
    func mark(_ text: String, selection: NSRange, activeUnit: NSRange?)
    /// False only if nothing was sent. A sent text counts as committed.
    func insert(_ text: String) -> Bool
}

public enum SelectionMode: String, CaseIterable {
    case manual, preselect, smart

    public var title: String {
        switch self {
        case .manual: return "手動選字"
        case .preselect: return "聯想預選"
        case .smart: return "智慧選字"
        }
    }
}

public enum ArrayScope: Int, CaseIterable {
    /// The order of the list of DIME 2, and its stored numbers (BaseStructure.h, ARRAY_SCOPE).
    case big5 = 5, extA = 0, extAB = 1, extAD = 2, extAJ = 3, array40 = 4

    public var title: String {
        switch self {
        case .big5: return "行列30 Big5 (繁體中文)"
        case .extA: return "行列30 Unicode Ext-A"
        case .extAB: return "行列30 Unicode Ext-AB"
        case .extAD: return "行列30 Unicode Ext-A~D"
        case .extAJ: return "行列30 Unicode Ext-A~J"
        case .array40: return "行列40 Big5"
        }
    }
    /// 打滿四碼自動上字 is only for these two.
    public var isBig5: Bool { self == .big5 || self == .array40 }
}

/// 智慧選字保留長度, with the values of DIME 2.
public enum SmartLength: Int, CaseIterable {
    case eight, sixteen, thirtyTwo, sixtyFour
    public var characters: Int { 8 << rawValue }
    public var title: String { "\(characters) 字" }
}

/// 鍵盤對應選擇, with the values of DIME 2.
public enum PhoneticKeyboard: Int, CaseIterable {
    case standard, eten
    public var title: String { self == .standard ? "標準鍵盤" : "倚天鍵盤" }

    /// 倚天 to standard keys, as vpEtenKeyToStandardKeyTable of DIME 2. A key that is missing types nothing.
    static let etenKeys: [Character: Character] = Dictionary(uniqueKeysWithValues:
        zip("abcdefghijklmnopqrstuvwxyz',-./01234789;=?", "81v2uzrc9bdxasiqoknwme,j.lh5/tg;7634f0py-?"))
}

/// Shift英數模式數字鍵行為, with the values of DIME 2 (Define.h, IME_SHIFT_ENGLISH_DIGIT_MODE).
public enum ShiftDigitMode: Int, CaseIterable {
    case capsOffSymbol, capsOffDigit, alwaysSymbol
    public var title: String { ["CapsLock 關輸出符號", "CapsLock 關輸出數字", "永遠輸出符號"][rawValue] }
}

/// Shift英數模式其他符號鍵行為, with the values of DIME 2.
public enum ShiftPunctuationMode: Int, CaseIterable {
    case capsOffBase, capsOffShifted, alwaysShifted
    public var title: String { ["CapsLock 關輸出基礎符號", "CapsLock 關輸出上排符號", "永遠輸出上排符號"][rawValue] }
}

/// 全半形輸入模式, with the values of DIME 2.
public enum FullHalfMode: Int, CaseIterable {
    case shiftSpace, halfWidth, fullWidth
    public var title: String { ["以 Shift-Space 熱鍵切換", "半型", "全型"][rawValue] }

    /// `toggled`: the state that Shift-Space has set.
    public func isFullWidth(toggled: Bool) -> Bool {
        switch self {
        case .shiftSpace: return toggled
        case .halfWidth: return false
        case .fullWidth: return true
        }
    }

    /// The full-width character of a printable ASCII character (Global::FullWidthCharTable of DIME 2).
    public static func widen(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { scalar in
            guard (0x20...0x7E).contains(scalar.value) else { return scalar }
            return Unicode.Scalar(scalar.value == 0x20 ? 0x3000 : scalar.value + 0xFEE0) ?? scalar
        }))
    }
}

/// 預設輸入模式, with the values of DIME 2.
public enum DefaultInputMode: Int, CaseIterable {
    case chinese, english
    public var title: String { self == .chinese ? "中文模式" : "英數模式" }
}

/// 九宮格數字鍵盤, with the values of DIME 2 (Define.h, NUMERIC_PAD).
public enum NumericKeypadMode: Int, CaseIterable {
    case numbers, codeKeys, codeKeysOnlyWhileComposing
    public var title: String { ["數字鍵盤輸入數字符號", "數字鍵盤輸入字根", "僅用數字鍵盤輸入字根"][rawValue] }
}

public struct Options: Equatable {
    public var method: InputMethod = .phonetic
    public var horizontal = true
    public var arrayScope: ArrayScope = .extA
    /// 字集查詢範圍 of 注音, 倉頡 and 大易: the place in Charset.titles.
    public var charsetScope = 0
    public var selection: SelectionMode = .manual
    public var smart: Bool { selection == .smart }
    /// Nil: the default of the method, as in DIME 2.
    public var smartLength: SmartLength?
    public var smartRetention: Int { (smartLength ?? (method == .phonetic ? .sixteen : .eight)).characters }
    /// 提示聯想字詞
    public var suggestNext = true
    /// 以方向鍵換頁
    public var arrowPages = true
    /// 以空白鍵換頁. Nil: the default of the method, on for 注音 only.
    public var spaceAsPageDown: Bool?
    public var spacePages: Bool { spaceAsPageDown ?? (method == .phonetic) }
    /// 組字區最大長度, for 倉頡 and 大易. Nil: the default of the method, as in DIME 2.
    public var maxCodes: Int?
    var codeLimit: Int {
        switch method {
        case .cj: return maxCodes ?? 5
        case .dayi: return maxCodes ?? 4
        // DIME 2 has no such setting for 行列 and fixes it (SetupCompositionProcesseorEngine.cpp:72).
        case .array, .phonetic: return 5
        case .cj4, .cj5, .scj, .ecj: return 5
        case .tricode, .ez, .array10, .wb, .hs, .pinyin, .custom: return 30
        }
    }
    /// 打字時同步組字. Nil: the default of the method, on for 行列 only. 行列30 lists
    /// with each value.
    public var composeWhileTyping: Bool?
    /// The list of DIME 2 that follows the typing. 智慧選字 pauses it.
    var live: Bool { !array30 && !smart && (composeWhileTyping ?? array40) }
    /// 錯誤組字時清除字根
    public var clearOnError = true
    /// 僅接受輸入特別碼, for 行列. 行列40 has no 特別碼.
    public var arraySpecialOnly = false
    /// 特別碼提示, for 行列30.
    public var arraySpecialHint = true
    /// 反查輸入字根: the input method whose codes LIME shows for a word that it sends. Nil: (無).
    public var reverseLookup: InputMethod?
    /// 注音標點符號
    public var phoneticPunctuation = true
    /// 鍵盤對應選擇
    public var phoneticKeyboard: PhoneticKeyboard = .standard
    /// 打滿四碼自動上字, for 行列30 Big5 and 行列40.
    public var fourCodeCommit = false
    var fourCodes: Bool { method == .array && arrayScope.isBig5 && fourCodeCommit }
    /// 錯誤提示音
    public var errorSound = true
    /// 錯誤提示音顯示通知
    public var errorNotice = true
    /// 候選字提示音, for 大易.
    public var candidateSound = false
    /// 候選字包含表情符號
    public var emoji = false
    /// 以 Shift 鍵切換中／英. The floating window of 中文 and 英數 belongs to it.
    public var shiftSwitches = true
    public var shiftDigit: ShiftDigitMode = .capsOffSymbol
    public var shiftPunctuation: ShiftPunctuationMode = .capsOffBase
    public var fullHalf: FullHalfMode = .halfWidth
    public var defaultInput: DefaultInputMode = .chinese
    public var numericKeypad: NumericKeypadMode = .numbers
    public var simplified = false
    public var dayi = DayiPreferences()
    /// 二碼模式 of 大易
    public var dayiTwoCode = false
    /// 即時選字 of 二碼模式
    public var dayiTwoCodeLiveList = true
    public var twoCode: Bool { method == .dayi && dayiTwoCode }
    /// 數字字根對應 and 符號字根對應 of 自建, for a table without its keys.
    public var acceptNumbers = false
    public var acceptSymbols = false
    /// 自動上屏 of 行列10: so many codes go out at once. 0: none.
    public var autoCommit = 0
    public init() {}

    var array30: Bool { method == .array && arrayScope != .array40 }
    var array40: Bool { method == .array && arrayScope == .array40 }
    var table: String { array40 ? "array40" : method.rawValue }
    var keyPrefix: String { array40 ? "#array40/" : method.prefix }
    /// The extension tables of 行列30. Big5 has none.
    var arrayExtensions: Int { arrayScope == .big5 ? 0 : arrayScope.rawValue }
}

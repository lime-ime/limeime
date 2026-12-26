import Foundation
import CLime

public enum InputMethod: String, CaseIterable {
    case phonetic, array, cj, dayi
    public var title: String {
        switch self {
        case .phonetic: return "注音"
        case .array: return "行列"
        case .cj: return "倉頡"
        case .dayi: return "大易"
        }
    }
    var prefix: String {
        switch self {
        case .phonetic: return ""
        case .array: return "#a/"
        case .cj: return "#c/"
        case .dayi: return "#d/"
        }
    }
}

public enum Key: Equatable {
    case character(Character), shiftedDigit(Character), dayiAddress(DayiAddressKey)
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

    init(_ options: Options, model: Model) {
        method = options.method
        let table = options.table
        let selectors = model.info(table, "selkey") ?? ""
        if method == .dayi {
            keys = Array((" " + (selectors.isEmpty ? "'[]-\\\"{}_" : selectors)).prefix(10))
        } else {
            keys = Array((selectors.isEmpty ? "1234567890" : selectors).prefix(10))
        }
        endKeys = method == .phonetic ? model.info(table, "endkey") ?? "3467" : ""
        symbolKeys = method == .phonetic ? model.info("phonetic_symbol", "imkeys") ?? "" : ""
        let alphabet = model.info(table, "imkeys") ?? (method == .dayi
            ? "1234567890qwertyuiopasdfghjkl;zxcvbnm,./" : "abcdefghijklmnopqrstuvwxyz")
        let labels = model.info(table, "imkeynames")?.components(separatedBy: "|")
            ?? (method == .dayi
                ? "言牛目四王門田米足金石山一工糸火艸木口耳人革日土手鳥月立女虫心水鹿禾馬魚雨力舟竹"
                : "日月金木水火土竹戈十大中一弓人心手口尸廿山女田難卜重").map(String.init)
        names = Dictionary(zip(alphabet, labels), uniquingKeysWith: { first, _ in first })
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
    var allowsContext: Bool { get }
    var contextIsCurrent: Bool { get }
    func mark(_ text: String, selection: NSRange, activeUnit: NSRange?)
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
    case extA, extAB, extAD, extAJ, array40

    public var title: String {
        switch self {
        case .extA: return "行列30 Ext-A"
        case .extAB: return "行列30 Ext-AB"
        case .extAD: return "行列30 Ext-A～D"
        case .extAJ: return "行列30 Ext-A～J"
        case .array40: return "行列40 Big5"
        }
    }
}

public struct Options: Equatable {
    public var method: InputMethod = .phonetic
    public var horizontal = true
    public var arrayScope: ArrayScope = .extA
    public var selection: SelectionMode = .manual
    public var smart: Bool { selection == .smart }
    public var smartRetention: Int { method == .phonetic ? 16 : 8 }
    public var simplified = false
    public var dayi = DayiPreferences()
    public init() {}

    var array30: Bool { method == .array && arrayScope != .array40 }
    var array40: Bool { method == .array && arrayScope == .array40 }
    var table: String { array40 ? "array40" : method.rawValue }
    var keyPrefix: String { array40 ? "#array40/" : method.prefix }
}

import Foundation
import LimeCoreC

/// 字集查詢範圍 of DIME 2 for 注音, 倉頡 and 大易. It only hides candidates when LIME lists them.
/// 行列 has its own scope, ArrayScope.
public enum Charset {
    /// The values of DIME 2, in the order of its stored number. 行列 has none here.
    public static func titles(for method: InputMethod) -> [String] {
        switch method {
        case .phonetic: return ["Big5 繁體中文", "Unicode ExtA", "Unicode ExtAB"]
        case .cj, .dayi: return ["完整字集", "Big5 繁體中文"]
        case .array: return []
        }
    }

    private struct Bits {
        let bytes: [UInt8]
        init(_ text: String) { bytes = Array(Data(base64Encoded: text, options: .ignoreUnknownCharacters)!) }
        func contains(_ unit: UInt16) -> Bool { bytes[Int(unit >> 3)] & (1 << UInt8(unit & 7)) != 0 }
    }

    private static let codePage950 = Bits(CharsetTables.codePage950)
    private static let big5 = Bits(CharsetTables.big5)
    /// 彞酶鴴 are outside Big5, but 1.3 of DIME listed them (PhoneticNewReadings.h).
    private static let oldCharacters = Set("彞酶鴴".utf16)
    /// By UTF-16 units. A String comparison of Swift takes a compatibility ideograph for its unified one.
    private static let newReadings: [String: Set<UInt16>] = Dictionary(uniqueKeysWithValues:
        CharsetTables.newPhoneticReadings.split(separator: "\n").map { line in
            let parts = line.split(separator: "\t")
            return (String(parts[0]), Set(parts[1].utf16))
        })

    /// 注音, as CPhoneticFile::Keeps of DIME 2 (File.cpp). It tests only the first UTF-16 unit of a word.
    static func phonetic(_ word: String, scope: Int) -> Bool {
        if scope == 2 { return true }
        guard let unit = word.utf16.first else { return false }
        if (0x3105...0x3129).contains(unit) || [0x02C7, 0x02CA, 0x02CB, 0x02D9].contains(unit) { return true }
        if scope == 1 && ((0x3400...0x4DBF).contains(unit) || (0x4E00...0x9FFF).contains(unit) || unit == 0x3007) {
            return true
        }
        return big5.contains(unit)
    }

    /// 注音 with Big5 in 手動選字 and 聯想預選: also without the readings that 1.3 of DIME did not have.
    static func firstReading(_ code: String, _ word: String) -> Bool {
        guard let unit = word.utf16.first else { return false }
        if oldCharacters.contains(unit) { return true }
        return phonetic(word, scope: 0) && newReadings[code]?.contains(unit) != true
    }

    /// 行列30 Big5 with 打滿四碼自動上字, as CMemoryFile::KeepsRow of DIME 2 (File.cpp): the symbol codes, a few marks,
    /// and the single characters of the original Big5 set with up to four keys.
    static func fourCode(_ code: String, _ word: String) -> Bool {
        let keys = code.lowercased()
        if (keys.count == 2 && keys.hasPrefix("w") || keys.count == 3 && keys.hasPrefix("hg")),
           keys.last?.isASCII == true, keys.last?.isNumber == true { return true }
        guard word.utf16.count == 1, let unit = word.utf16.first else { return false }
        if [",，", ".。", ";：", ";；", ";〇", "ou〇"].contains(keys + word) { return true }
        // Without the ETen characters F9D6 to F9DC and the two second codes C94A and DDFC.
        return keys.count <= 4 && big5.contains(unit) && !"碁銹裏墻恒粧嫺\u{FA0C}\u{FA0D}".utf16.contains(unit)
    }

    /// 倉頡 and 大易 with Big5, as CMemoryFile::KeepsValue of DIME 2 (File.cpp). It keeps phrases, symbols,
    /// numbers and the characters of plane 1. Windows drops the other ideographs and letters outside code page 950.
    static func codePage(_ word: String) -> Bool {
        let units = Array(word.utf16)
        if units.count == 2 && UTF16.isLeadSurrogate(units[0]) && UTF16.isTrailSurrogate(units[1]) {
            return word.unicodeScalars.first!.value < 0x20000
        }
        guard units.count == 1, !codePage950.contains(units[0]), let scalar = Unicode.Scalar(units[0]) else { return true }
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: return false
        default: return !scalar.properties.isIdeographic
        }
    }
}

extension Options {
    /// Nil: the method lists every candidate of a code. `readsCode`: the test needs the code of the row.
    var charsetFilter: (readsCode: Bool, keeps: (_ code: String, _ word: String) -> Bool)? {
        switch method {
        case .phonetic where charsetScope == 2: return nil
        // 智慧選字 lists all readings of its character set (SetupCompositionProcesseorEngine.cpp:252).
        case .phonetic where charsetScope == 0 && !smart: return (true, Charset.firstReading)
        case .phonetic:
            let scope = charsetScope
            return (false, { Charset.phonetic($1, scope: scope) })
        case .cj where charsetScope == 1, .dayi where charsetScope == 1: return (false, { Charset.codePage($1) })
        case .cj, .dayi, .array: return nil
        }
    }

    /// 反查輸入字根 of 注音 takes the number of the current method's scope, whatever it means there
    /// (ReverseConversionProvider.cpp). So with 倉頡 or 大易 完整字集 it looks up only Big5 characters.
    /// The codes of the other methods are not filtered.
    func listsReading(of word: String) -> Bool {
        if method == .phonetic && charsetScope == 0 && !smart && Charset.firstReading("", word) { return true }
        return Charset.phonetic(word, scope: method == .array ? 0 : charsetScope)
    }
}

extension Document {
    /// The rows of the main table of 行列30 within 字集查詢範圍, or their codes.
    func arrayWords(_ code: String, mode: Int = LimeDeskArrayConvert, codes: Bool = false) -> [String] {
        let scope = options.arrayExtensions
        // DIME 2 has no Big5 table of the 詞庫, so a phrase code (') has no filter.
        guard options.arrayScope == .big5, !code.hasSuffix("'") else { return model.array(code, mode: mode, extensions: scope, codes: codes) }
        let words = model.array(code, mode: mode, extensions: scope)
        let rows = codes || options.fourCodes ? model.array(code, mode: mode, extensions: scope, codes: true) : words
        return zip(rows, words).filter { row, word in
            options.fourCodes ? Charset.fourCode(row, word) : Charset.codePage(word)
        }.map { codes ? $0 : $1 }
    }

    /// The words of a typed code within 字集查詢範圍, or the codes of their rows.
    func typedWords(_ table: String, _ code: String, codes: Bool = false) -> [String] {
        guard let filter = options.charsetFilter else { return model.words(table, code, codes: codes) }
        let words = model.words(table, code)
        let rows = codes || filter.readsCode ? model.words(table, code, codes: true) : words
        return zip(rows, words).filter { filter.keeps($0, $1) }.map { codes ? $0 : $1 }
    }
}

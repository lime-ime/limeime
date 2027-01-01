import Foundation

/// 色彩模式 of DIME 2, with its stored numbers (Define.h, IME_COLOR_MODE).
public enum CandidateColorMode: Int, CaseIterable {
    case system, light, dark, custom

    public var title: String {
        switch self {
        case .system: return "跟隨系統模式"
        case .light: return "淡色模式"
        case .dark: return "深色模式"
        case .custom: return "自訂"
        }
    }
}

/// The six colours of the candidate window, in the order of the 色彩 grid of DIME 2.
public enum CandidateColor: Int, CaseIterable {
    case item, selected, itemBackground, phrase, number, selectedBackground

    public var title: String {
        switch self {
        case .item: return "候選字文字"
        case .selected: return "選取文字"
        case .itemBackground: return "候選字背景"
        case .phrase: return "聯想詞文字"
        case .number: return "編號文字"
        case .selectedBackground: return "選取背景"
        }
    }
}

/// Colours are 0xRRGGBB.
public struct CandidatePalette: Equatable {
    private var values: [Int]

    private init(_ values: [Int]) { self.values = values }

    public subscript(color: CandidateColor) -> Int {
        get { values[color.rawValue] }
        set { values[color.rawValue] = newValue }
    }

    /// Define.h of DIME 2. Its light background is the Windows colour 3DHIGHLIGHT, which is white.
    public static let light = CandidatePalette([0x000000, 0xFFFFFF, 0xFFFFFF, 0x008000, 0xB4B4B4, 0x63B4FB])
    public static let dark = CandidatePalette([0xDCDCDC, 0xFFFFFF, 0x1E1E1E, 0x90EE90, 0x808080, 0x0078D7])

    private static func channels(_ color: Int) -> [Int] { [color >> 16 & 0xFF, color >> 8 & 0xFF, color & 0xFF] }

    /// DIME 2 inverts a text colour that cannot be read on its background (Globals.h, IsTooSimilar).
    public static func readable(_ text: Int, on background: Int) -> Int {
        let difference = zip(channels(text), channels(background)).reduce(0) { $0 + abs($1.0 - $1.1) }
        return difference < 80 ? text ^ 0xFFFFFF : text
    }

    /// 30% darker than a light background, 30% lighter than a dark one (CandidateWindow.cpp).
    public var border: Int {
        let parts = Self.channels(self[.itemBackground])
        let light = (299 * parts[0] + 587 * parts[1] + 114 * parts[2]) / 1000 > 128
        return parts.map { light ? $0 * 70 / 100 : min(255, $0 + (255 - $0) * 30 / 100) }
            .reduce(0) { $0 << 8 | $1 }
    }
}

public struct CandidateStyle: Equatable {
    /// The size that LIME had before 字型設定.
    public static let defaultSize = 15.0

    public var mode = CandidateColorMode.system
    /// The colours of 自訂. DIME 2 starts them as the light ones.
    public var custom = CandidatePalette.light
    /// A PostScript name. Empty: the system font.
    public var fontName = ""
    public var fontSize = CandidateStyle.defaultSize

    public init() {}

    public func palette(dark: Bool) -> CandidatePalette {
        switch mode {
        case .system: return dark ? .dark : .light
        case .light: return .light
        case .dark: return .dark
        case .custom: return custom
        }
    }
}

public extension Page {
    /// The list of 預覽, with the first words of DIME 2.
    static func sample(horizontal: Bool, count: Int = 6) -> Page {
        Page(words: Array(["國", "過", "鍋", "裹", "鴿", "擱"].prefix(count)), keys: Array("123456".prefix(count)),
             selected: 0, expanded: false, horizontal: horizontal, suggestions: false, revision: 0)
    }
}

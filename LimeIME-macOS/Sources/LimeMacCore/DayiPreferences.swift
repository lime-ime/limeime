import Carbon

public struct DayiPreferences: Equatable {
    public static let addressSymbolsKey = "dayi.addressSymbols"
    public var addressSymbols = false
    public init() {}
}

/// Physical address keys in standard Dayi. These are output commands, not table codes.
public enum DayiAddressKey: Character, CaseIterable {
    case grave = "`", quote = "'", leftBracket = "[", rightBracket = "]", minus = "-", backslash = "\\"

    public init?(physicalKey: UInt16, unmodified: Bool) {
        guard unmodified else { return nil }
        switch Int(physicalKey) {
        case kVK_ANSI_Grave: self = .grave
        case kVK_ANSI_Quote: self = .quote
        case kVK_ANSI_LeftBracket: self = .leftBracket
        case kVK_ANSI_RightBracket: self = .rightBracket
        case kVK_ANSI_Minus: self = .minus
        case kVK_ANSI_Backslash: self = .backslash
        default: return nil
        }
    }

    func output(symbols: Bool) -> String {
        switch self {
        case .grave: return symbols ? "：" : "巷"
        case .quote: return symbols ? "，" : "號"
        case .leftBracket: return symbols ? "。" : "路"
        case .rightBracket: return symbols ? "？" : "街"
        case .minus: return symbols ? "、" : "鄉"
        case .backslash: return symbols ? "；" : "鎮"
        }
    }
}

import Carbon

/// A key with Shift, for Shift英數模式 of DIME 2: Shift-typing of English in Chinese mode.
public struct ShiftedKey: Equatable {
    /// The character of the key without Shift and with it, from the keyboard layout.
    public let base: Character
    public let symbol: Character
    public let capsLock: Bool

    public init(base: Character, symbol: Character, capsLock: Bool) {
        self.base = base
        self.symbol = symbol
        self.capsLock = capsLock
    }

    /// Config.h, UseShiftedPunctuation, and KeyHandler.cpp, _HandleCompositionShiftEnglishInput.
    func output(_ options: Options) -> Character {
        if base.isNumber {
            switch options.shiftDigit {
            case .capsOffSymbol: return capsLock ? base : symbol
            case .capsOffDigit: return capsLock ? symbol : base
            case .alwaysSymbol: return symbol
            }
        }
        switch options.shiftPunctuation {
        case .capsOffBase: return capsLock ? symbol : base
        case .capsOffShifted: return capsLock ? base : symbol
        case .alwaysShifted: return symbol
        }
    }
}

/// The controller handles reserved shortcuts before adapting a normal key-down.
public enum MacTypingEvent {
    public struct Modifiers: OptionSet {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }

        public static let shift = Self(rawValue: 1 << 0)
        public static let control = Self(rawValue: 1 << 1)
        public static let option = Self(rawValue: 1 << 2)
        public static let command = Self(rawValue: 1 << 3)
        public static let function = Self(rawValue: 1 << 4)
        public static let capsLock = Self(rawValue: 1 << 5)
    }

    public static func key(code: UInt16, characters: String?, modifiers: Modifiers,
                           options: Options, suggestions: Bool) -> Key {
        guard modifiers.intersection([.control, .option, .command]).isEmpty else { return .pass }
        if let character = keypad[Int(code)] { return .keypad(character, shifted: modifiers.contains(.shift)) }
        if options.twoCode {
            // 二碼模式 has its own uses of the address keys.
            if Int(code) == kVK_Tab { return .tab }
            if [kVK_UpArrow, kVK_DownArrow, kVK_PageUp, kVK_PageDown].contains(Int(code)),
               !modifiers.intersection([.shift, .capsLock]).isEmpty { return .idleArrow }
        } else if options.method == .dayi,
           let address = DayiAddressKey(physicalKey: code,
                                       unmodified: modifiers.intersection([.shift, .function]).isEmpty) {
            return .dayiAddress(address)
        }
        if let key = navigation[Int(code)] { return key }
        if modifiers.contains(.shift), suggestions, let digit = digits[Int(code)] {
            return .shiftedDigit(digit)
        }
        guard let character = characters?.first, character.isASCII, !character.isWhitespace else { return .pass }
        return .character(character)
    }

    /// Nil unless the key has Shift and types a digit or a symbol of the main keyboard.
    public static func shifted(code: UInt16, unshifted: String?, characters: String?, modifiers: Modifiers) -> ShiftedKey? {
        guard modifiers.contains(.shift), modifiers.intersection([.control, .option, .command]).isEmpty,
              keypad[Int(code)] == nil, let base = unshifted?.first, let symbol = characters?.first,
              base.isASCII, symbol.isASCII, !base.isLetter, !base.isWhitespace, !symbol.isWhitespace else { return nil }
        return ShiftedKey(base: base, symbol: symbol, capsLock: modifiers.contains(.capsLock))
    }

    private static let navigation: [Int: Key] = [
        kVK_Return: .enter, kVK_ANSI_KeypadEnter: .enter, kVK_Space: .space,
        kVK_Escape: .escape, kVK_Delete: .backspace, kVK_ForwardDelete: .delete,
        kVK_LeftArrow: .left, kVK_RightArrow: .right, kVK_UpArrow: .up, kVK_DownArrow: .down,
        kVK_Home: .home, kVK_End: .end, kVK_PageUp: .pageUp, kVK_PageDown: .pageDown
    ]

    private static let keypad: [Int: Character] = [
        kVK_ANSI_Keypad0: "0", kVK_ANSI_Keypad1: "1", kVK_ANSI_Keypad2: "2", kVK_ANSI_Keypad3: "3",
        kVK_ANSI_Keypad4: "4", kVK_ANSI_Keypad5: "5", kVK_ANSI_Keypad6: "6", kVK_ANSI_Keypad7: "7",
        kVK_ANSI_Keypad8: "8", kVK_ANSI_Keypad9: "9", kVK_ANSI_KeypadDecimal: ".", kVK_ANSI_KeypadPlus: "+",
        kVK_ANSI_KeypadMinus: "-", kVK_ANSI_KeypadMultiply: "*", kVK_ANSI_KeypadDivide: "/",
        kVK_ANSI_KeypadEquals: "="
    ]

    private static let digits: [Int: Character] = [
        kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3", kVK_ANSI_4: "4", kVK_ANSI_5: "5",
        kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9", kVK_ANSI_0: "0"
    ]
}

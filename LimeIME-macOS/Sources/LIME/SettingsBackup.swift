import AppKit
import LimeIME
import LimeMacCore

/// The settings of the Mac as preferences/lime_prefs.json of a backup: the names of the phones in `preferences`, and in
/// `methods` the names and numbers of the DIME settings files (Config.cpp of DIME 2).
enum SettingsBackup {
    static let platform = "macos"
    /// The fields of the last restored settings that the Mac does not know, as one JSON object of the same form.
    static let keptKey = "backupUnknownFields"
    /// The 注音 keyboard of a phone and the choice of the Mac at that restore: "type" and "mac".
    static let layoutKey = "backupPhoneLayout"
    /// Values of the last restores that the Mac cannot show, with what the Mac showed instead.
    static let unshownKey = "backupUnshownValues"
    /// Values that are one setting on the Mac.
    private static let fontNames = ["FontFaceName", "FontWeight", "FontItalic", "MacFontName"]
    private static let phoneNames = ["han_convert_option", "similiar_enable", "phonetic_keyboard_type"]
    private static let names: [(InputMethod, String)] = [(.phonetic, "phonetic"), (.array, "array"), (.cj, "cangjie"), (.dayi, "dayi")]
        + InputMethod.allCases.filter(\.followsLime).map { ($0, $0.rawValue) }
    private static let colors: [(CandidateColor, String)] = [
        (.item, "ItemColor"), (.phrase, "PhraseColor"), (.number, "NumberColor"), (.itemBackground, "ItemBGColor"),
        (.selected, "SelectedItemColor"), (.selectedBackground, "SelectedBGItemColor")]

    static func register() {
        MacPreferenceBackup.write = { try manifest(from: $0) }
        MacPreferenceBackup.read = { try restore($0, into: $1) }
    }

    /// 0xRRGGBB of the Mac and 0x00BBGGRR of DIME. The same step both ways.
    static func reversed(_ color: Int) -> Int { (color & 0xFF) << 16 | (color & 0xFF00) | (color >> 16 & 0xFF) }

    static func manifest(from defaults: UserDefaults) throws -> Data {
        let chosen = Preferences.options(from: defaults)
        var preferences: [String: Any] = [
            "han_convert_option": chosen.simplified ? 1 : 0,
            "similiar_enable": chosen.suggestNext
        ]
        var methods: [String: Any] = [:]
        // A table that DIME does not have is in the backup once the user has set something for it.
        let own = defaults.dictionaryRepresentation().keys
        for (method, name) in names where !method.followsLime || own.contains(where: { $0.hasSuffix("-" + method.rawValue) }) {
            let options = Preferences.options(from: defaults, for: method)
            preferences[method.rawValue + "_im_reverselookup"] = options.reverseLookup?.rawValue ?? "none"
            if method == .phonetic {
                preferences["phonetic_keyboard_type"] = options.phoneticKeyboard == .eten ? "et_41" : "standard"
                // A keyboard that the Mac does not have goes back to the phone while the choice here is the same.
                if let phone = defaults.dictionary(forKey: layoutKey), let type = phone["type"] as? String,
                   phone["mac"] as? Int == options.phoneticKeyboard.rawValue {
                    preferences["phonetic_keyboard_type"] = type
                }
            }
            var written = values(of: method, options, defaults)
            for record in (unshown(defaults)[name] ?? [:]).values {
                guard let kept = record["kept"], let shown = record["mac"],
                      shown.allSatisfy({ same($0.value, written[$0.key]) }) else { continue }
                written.merge(kept) { _, other in other }
            }
            methods[name] = written
        }
        // The fields that the Mac does not know go out as they came.
        let kept = defaults.data(forKey: keptKey)
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        preferences.merge(kept["preferences"] as? [String: Any] ?? [:]) { own, _ in own }
        for (name, value) in kept["methods"] as? [String: Any] ?? [:] {
            if let own = methods[name] as? [String: Any], let other = value as? [String: Any] {
                methods[name] = own.merging(other) { own, _ in own }
            } else if methods[name] == nil {
                methods[name] = value
            }
        }
        // 自建. The Mac has no settings of its own for it.
        if methods["generic"] == nil { methods["generic"] = [String: Any]() }
        var root: [String: Any] = ["schema": 1, "sourcePlatform": platform, "preferences": preferences, "methods": methods]
        root.merge(kept) { own, _ in own }
        return try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
    }

    private static func values(of method: InputMethod, _ options: Options, _ defaults: UserDefaults) -> [String: Any] {
        func flag(_ on: Bool) -> Int { on ? 1 : 0 }
        let style = Preferences.candidateStyle(from: defaults, for: method)
        var result: [String: Any] = [
            "PreselectCandidate": SelectionMode.allCases.firstIndex(of: options.selection) ?? 0,
            "HorizontalCandidate": flag(options.horizontal),
            "DoHanConvert": flag(options.simplified),
            "MakePhrase": flag(options.suggestNext),
            "ArrowKeySWPages": flag(options.arrowPages),
            "SpaceAsPageDown": flag(options.spacePages),
            "SmartBufferMode": (options.smartLength ?? (method == .phonetic ? .sixteen : .eight)).rawValue,
            "AutoCompose": flag(options.composeWhileTyping ?? (method == .array)),
            "ClearOnBeep": flag(options.clearOnError),
            "DoBeep": flag(options.errorSound),
            "DoBeepNotify": flag(options.errorNotice),
            "DoBeepOnCandi": flag(options.candidateSound),
            "ShowNotifyDesktop": flag(options.modeNotice),
            "EmojiCandidate": flag(options.emoji),
            "ShiftEnglishDigitMode": options.shiftDigit.rawValue,
            "ShiftEnglishPunctuationMode": options.shiftPunctuation.rawValue,
            "DoubleSingleByteMode": options.fullHalf.rawValue,
            "ActivatedKeyboardMode": flag(options.defaultInput == .chinese),
            "NumericPad": options.numericKeypad.rawValue,
            "ReverseLookup": options.reverseLookup?.rawValue ?? "",
            "MacEnglishShortcut": Preferences.englishShortcut(from: defaults, for: method).rawValue,
            "ColorMode": style.mode.rawValue,
            "FontSize": Int(style.fontSize.rounded()),
            "MacFontName": style.fontName,
            "FontFaceName": "",
            "FontWeight": 400,
            "FontItalic": 0
        ]
        for (color, name) in colors { result[name] = reversed(style.custom[color]) }
        if !style.fontName.isEmpty, let font = NSFont(name: style.fontName, size: style.fontSize) {
            let traits = NSFontManager.shared.traits(of: font)
            result["FontFaceName"] = font.familyName ?? ""
            result["FontWeight"] = traits.contains(.boldFontMask) ? 700 : 400
            result["FontItalic"] = flag(traits.contains(.italicFontMask))
        }
        switch method {
        case .phonetic:
            result["PhoneticPunctuation"] = flag(options.phoneticPunctuation)
            result["PhoneticKeyboardLayout"] = options.phoneticKeyboard.rawValue
            // DIME stores 1, 3, 2 for the places 0, 1, 2 of its list (Config.h, StoredCharsetScope).
            result["Big5Filter"] = [1, 3, 2][options.charsetScope]
        case .array:
            result["ArrayScope"] = options.arrayScope.rawValue
            result["ArrayForceSP"] = flag(options.arraySpecialOnly)
            result["ArrayNotifySP"] = flag(options.arraySpecialHint)
            result["ArrayAutoCommit"] = flag(options.fourCodeCommit)
        case .cj:
            result["MaxCodes"] = options.maxCodes ?? 5
            result["Big5Filter"] = options.charsetScope
        case .dayi:
            result["MaxCodes"] = options.maxCodes ?? 4
            result["Big5Filter"] = options.charsetScope
            result["DayiArticleMode"] = flag(options.dayi.addressSymbols)
            result["DayiTwoCode"] = flag(options.dayiTwoCode)
            result["DayiTwoCodeLiveList"] = flag(options.dayiTwoCodeLiveList)
        default:
            break
        }
        return result
    }

    /// A missing name, or a value that the Mac does not have, changes nothing. False: not a manifest.
    @discardableResult
    static func restore(_ data: Data, into defaults: UserDefaults) throws -> Bool {
        guard data.count <= 1 << 20,
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["schema"] as? Int == 1,
              let preferences = root["preferences"] as? [String: Any] else { return false }
        let methods = root["methods"] as? [String: Any] ?? [:]
        try keep(root, preferences, methods, defaults)
        // The data layer reads the layout of 注音 under the name of the phones.
        if let type = preferences["phonetic_keyboard_type"] as? String { defaults.set(type, forKey: "phonetic_keyboard_type") }
        for (method, name) in names {
            var values = methods[name] as? [String: Any] ?? [:]
            func fallback(_ key: String, _ value: Any?) {
                if values[key] == nil, let value { values[key] = value }
            }
            if let han = preferences["han_convert_option"] as? Int, han == 0 || han == 1 { fallback("DoHanConvert", han) }
            fallback("MakePhrase", (preferences["similiar_enable"] as? Bool).map { $0 ? 1 : 0 })
            if let source = preferences[method.rawValue + "_im_reverselookup"] as? String {
                fallback("ReverseLookup", source == "none" ? "" : source)
            }
            if method == .phonetic {
                switch preferences["phonetic_keyboard_type"] as? String {
                case "standard": fallback("PhoneticKeyboardLayout", 0)
                case "et_41", "eten", "et41", "phoneticet41": fallback("PhoneticKeyboardLayout", 1)
                default: break
                }
            }
            apply(values, to: method, defaults)
        }
        try keepUnshown(methods, defaults)
        if let type = preferences["phonetic_keyboard_type"] as? String {
            let mac = Preferences.options(from: defaults, for: .phonetic).phoneticKeyboard.rawValue
            if ["standard", "et_41"].contains(type) { defaults.removeObject(forKey: layoutKey) }
            else { defaults.set(["type": type, "mac": mac] as [String: Any], forKey: layoutKey) }
        }
        return true
    }

    private typealias Unshown = [String: [String: [String: [String: Any]]]]

    private static func unshown(_ defaults: UserDefaults) -> Unshown {
        defaults.data(forKey: unshownKey).flatMap { try? JSONSerialization.jsonObject(with: $0) as? Unshown } ?? [:]
    }

    private static func same(_ value: Any, _ other: Any?) -> Bool {
        other.map { (value as AnyObject).isEqual($0 as AnyObject) } ?? false
    }

    private static func keepUnshown(_ methods: [String: Any], _ defaults: UserDefaults) throws {
        var all = unshown(defaults)
        for (method, name) in names {
            let incoming = methods[name] as? [String: Any] ?? [:]
            let shown = values(of: method, Preferences.options(from: defaults, for: method), defaults)
            var records = all[name] ?? [:]
            for key in incoming.keys where shown[key] != nil {
                let group = fontNames.contains(key) ? fontNames : [key]
                let kept = incoming.filter { group.contains($0.key) }
                if kept.allSatisfy({ same($0.value, shown[$0.key]) }) {
                    records[group[0]] = nil
                } else {
                    records[group[0]] = ["kept": kept, "mac": shown.filter { group.contains($0.key) }]
                }
            }
            all[name] = records.isEmpty ? nil : records
        }
        defaults.set(try JSONSerialization.data(withJSONObject: all, options: [.sortedKeys]), forKey: unshownKey)
    }

    private static func keep(_ root: [String: Any], _ preferences: [String: Any], _ methods: [String: Any],
                             _ defaults: UserDefaults) throws {
        // The unknown fields of an earlier backup stay. A newer value of the same name counts.
        let earlier = defaults.data(forKey: keptKey)
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        func joined(_ old: Any?, _ new: [String: Any]) -> [String: Any] {
            (old as? [String: Any] ?? [:]).merging(new) { _, newer in newer }
        }
        var kept = joined(earlier, root.filter { !["schema", "sourcePlatform", "preferences", "methods"].contains($0.key) })
        var others = methods
        for (method, name) in names {
            let known = values(of: method, Preferences.options(from: defaults, for: method), defaults)
            let unknown = (methods[name] as? [String: Any] ?? [:]).filter { known[$0.key] == nil }
            others[name] = unknown.isEmpty ? nil : unknown
        }
        let phone = Set(phoneNames + names.map { $0.0.rawValue + "_im_reverselookup" })
        kept["preferences"] = joined(earlier["preferences"], preferences.filter { !phone.contains($0.key) })
        var all = earlier["methods"] as? [String: Any] ?? [:]
        for (name, value) in others {
            all[name] = (value as? [String: Any]).map { joined(all[name], $0) } ?? value
        }
        kept["methods"] = all
        defaults.set(try JSONSerialization.data(withJSONObject: kept, options: [.sortedKeys]), forKey: keptKey)
    }

    private static func apply(_ values: [String: Any], to method: InputMethod, _ defaults: UserDefaults) {
        func set(_ value: Any, _ key: String) { defaults.set(value, forKey: Preferences.key(key, method)) }
        func number(_ name: String, in range: ClosedRange<Int>) -> Int? {
            (values[name] as? Int).flatMap { range.contains($0) ? $0 : nil }
        }
        func flag(_ name: String, _ key: String) {
            if let value = number(name, in: 0...1) { set(value == 1, key) }
        }
        func choice<Value: RawRepresentable>(_ name: String, _ key: String, _: Value.Type) where Value.RawValue == Int {
            if let value = values[name] as? Int, Value(rawValue: value) != nil { set(value, key) }
        }
        if let mode = number("PreselectCandidate", in: 0...2) { set(SelectionMode.allCases[mode].rawValue, PreferenceKey.selection) }
        flag("HorizontalCandidate", PreferenceKey.horizontal)
        flag("DoHanConvert", PreferenceKey.simplified)
        flag("MakePhrase", PreferenceKey.suggestNext)
        flag("ArrowKeySWPages", PreferenceKey.arrowPages)
        flag("SpaceAsPageDown", PreferenceKey.spaceAsPageDown)
        choice("SmartBufferMode", PreferenceKey.smartLength, SmartLength.self)
        flag("AutoCompose", PreferenceKey.composeWhileTyping)
        flag("ClearOnBeep", PreferenceKey.clearOnError)
        flag("DoBeep", "doBeep")
        flag("DoBeepNotify", "doBeepNotify")
        flag("DoBeepOnCandi", "doBeepOnCandi")
        flag("ShowNotifyDesktop", "showNotifyDesktop")
        flag("EmojiCandidate", "emojiCandidate")
        choice("ShiftEnglishDigitMode", PreferenceKey.shiftDigit, ShiftDigitMode.self)
        choice("ShiftEnglishPunctuationMode", PreferenceKey.shiftPunctuation, ShiftPunctuationMode.self)
        choice("DoubleSingleByteMode", PreferenceKey.fullHalf, FullHalfMode.self)
        if let chinese = number("ActivatedKeyboardMode", in: 0...1) {
            set((chinese == 1 ? DefaultInputMode.chinese : .english).rawValue, PreferenceKey.defaultInput)
        }
        choice("NumericPad", PreferenceKey.numericKeypad, NumericKeypadMode.self)
        if let source = values["ReverseLookup"] as? String,
           source.isEmpty || (InputMethod(rawValue: source) != nil && source != method.rawValue) {
            set(source, PreferenceKey.reverseLookup)
        }
        if let shortcut = values["MacEnglishShortcut"] as? String, EnglishShortcut(rawValue: shortcut) != nil {
            set(shortcut, PreferenceKey.englishShortcut)
        }
        applyAppearance(values, to: method, defaults)
        switch method {
        case .phonetic:
            flag("PhoneticPunctuation", PreferenceKey.phoneticPunctuation)
            choice("PhoneticKeyboardLayout", PreferenceKey.phoneticKeyboard, PhoneticKeyboard.self)
            if let stored = values["Big5Filter"] as? Int, let place = [1, 3, 2].firstIndex(of: stored) {
                set(place, PreferenceKey.charsetScope)
            }
        case .array:
            // Only 行列 has this one, so it has no name of a method.
            if let scope = values["ArrayScope"] as? Int, ArrayScope(rawValue: scope) != nil {
                defaults.set(scope, forKey: PreferenceKey.arrayExtensions)
            }
            flag("ArrayForceSP", PreferenceKey.arraySpecialOnly)
            flag("ArrayNotifySP", PreferenceKey.arraySpecialHint)
            flag("ArrayAutoCommit", PreferenceKey.fourCodeCommit)
        case .cj, .dayi:
            if let codes = number("MaxCodes", in: 1...20) { set(codes, PreferenceKey.maxCodes) }
            if let filter = number("Big5Filter", in: 0...1) { set(filter, PreferenceKey.charsetScope) }
            guard method == .dayi else { break }
            if let article = number("DayiArticleMode", in: 0...1) {
                defaults.set(article == 1, forKey: DayiPreferences.addressSymbolsKey)
            }
            flag("DayiTwoCode", PreferenceKey.dayiTwoCode)
            flag("DayiTwoCodeLiveList", PreferenceKey.dayiTwoCodeLiveList)
        default:
            break
        }
    }

    private static func applyAppearance(_ values: [String: Any], to method: InputMethod, _ defaults: UserDefaults) {
        func set(_ value: Any, _ key: String) { defaults.set(value, forKey: Preferences.key(key, method)) }
        if let mode = values["ColorMode"] as? Int, CandidateColorMode(rawValue: mode) != nil { set(mode, PreferenceKey.colorMode) }
        for (color, name) in colors {
            if let value = values[name] as? Int, (0...0xFFFFFF).contains(value) { set(reversed(value), PreferenceKey.color(color)) }
        }
        if let size = values["FontSize"] as? Double, size > 0, size <= 200 { set(size, PreferenceKey.fontSize) }
        // The exact font of a Mac first, then the family of DIME. A font that this Mac does not have changes nothing.
        let exact = values["MacFontName"] as? String
        let family = values["FontFaceName"] as? String
        if let exact, !exact.isEmpty, NSFont(name: exact, size: 12) != nil {
            set(exact, PreferenceKey.fontName)
        } else if let family, !family.isEmpty {
            var traits: NSFontTraitMask = []
            if values["FontItalic"] as? Int == 1 { traits.insert(.italicFontMask) }
            let weight = (values["FontWeight"] as? Int ?? 400) >= 600 ? 9 : 5
            if let font = NSFontManager.shared.font(withFamily: family, traits: traits, weight: weight, size: 12) {
                set(font.fontName, PreferenceKey.fontName)
            }
        } else if family == "" && (exact ?? "") == "" {
            set("", PreferenceKey.fontName)
        }
    }
}

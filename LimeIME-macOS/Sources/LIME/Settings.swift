import AppKit
import LimeMacCore
import LimeIME
import SwiftUI

private typealias Section = LimeSection
private typealias Picker = LimePicker

enum PreferenceKey {
    static let method = "method"
    static let selection = "selectionMode"
    static let horizontal = "horizontalCandidates"
    static let arrayExtensions = "arrayExtensions"
    static let simplified = "simplifiedOutput"
    static let englishShortcut = "englishShortcut"
    static let arraySpecialOnly = "arrayForceSP"
    static let arraySpecialHint = "arrayNotifySP"
    static let reverseLookup = "reverseLookup"
    static let charsetScope = "charsetScope"
    static let suggestNext = "suggestNextWords"
    static let arrowPages = "arrowKeyPages"
    static let spaceAsPageDown = "spaceAsPageDown"
    static let smartLength = "smartBufferMode"
    static let maxCodes = "maxCodes"
    static let composeWhileTyping = "autoCompose"
    static let clearOnError = "clearOnBeep"
    static let phoneticPunctuation = "phoneticPunctuation"
    static let phoneticKeyboard = "phoneticKeyboardLayout"
    static let fourCodeCommit = "arrayAutoCommit"
    static let numericKeypad = "numericKeypadMode"
    static let shiftDigit = "shiftEnglishDigitMode"
    static let shiftPunctuation = "shiftEnglishPunctuationMode"
    static let fullHalf = "doubleSingleByteMode"
    static let defaultInput = "defaultInputMode"
    static let dayiTwoCode = "dayiTwoCode"
    static let dayiTwoCodeLiveList = "dayiTwoCodeLiveList"
}

enum Preferences {
    static var availableMethods: [InputMethod] = [.phonetic, .array, .cj]

    /// The methods that lime.db says are off.
    static var offMethods: Set<InputMethod> = []
    /// The methods to type with.
    static var enabledMethods: [InputMethod] { availableMethods.filter { !offMethods.contains($0) } }

    static func enabledMethod(_ method: InputMethod) -> InputMethod {
        enabledMethods.contains(method) ? method : enabledMethods.first ?? .phonetic
    }

    static func availableMethod(_ method: InputMethod) -> InputMethod {
        availableMethods.contains(method) ? method : .phonetic
    }

    /// The sources of 反查輸入字根. DIME 2 leaves the current method out of its list (Config.cpp, LoadConfig).
    static func reverseLookupSources(for method: InputMethod) -> [InputMethod] {
        availableMethods.filter { $0 != method }
    }

    /// Each input method has its own value, as in DIME 2. No "." in the key: the settings window observes it.
    static func key(_ key: String, _ method: InputMethod) -> String { "\(key)-\(method.rawValue)" }

    /// The key to read. Until a method has its own value, it has the one that all methods shared before.
    /// That old value is never written again, so an update has nothing to copy and nothing to lose.
    private static func stored(_ name: String, _ method: InputMethod, _ defaults: UserDefaults) -> String {
        let own = key(name, method)
        return defaults.object(forKey: own) == nil ? name : own
    }

    static var options: Options { options(from: .standard) }

    /// The options of the given input method, or of the chosen one.
    static func options(from defaults: UserDefaults, for method: InputMethod? = nil) -> Options {
        var result = Options()
        result.method = method ??
            enabledMethod(InputMethod(rawValue: defaults.string(forKey: PreferenceKey.method) ?? "") ?? .phonetic)
        let chosen = result.method
        func read(_ name: String) -> String { stored(name, chosen, defaults) }
        let legacyMode: SelectionMode = defaults.bool(forKey: "smart") ? .smart : .manual
        result.selection = SelectionMode(rawValue: defaults.string(forKey: read(PreferenceKey.selection)) ?? "") ?? legacyMode
        result.horizontal = defaults.object(forKey: read(PreferenceKey.horizontal)) as? Bool ?? true
        // Only 行列 and only 大易 have these two, so one key each is already their own.
        result.arrayScope = ArrayScope(rawValue: defaults.integer(forKey: PreferenceKey.arrayExtensions)) ?? .extA
        result.simplified = defaults.bool(forKey: read(PreferenceKey.simplified))
        result.dayi.addressSymbols = defaults.bool(forKey: DayiPreferences.addressSymbolsKey)
        // These were never one value for all methods.
        func own(_ name: String) -> Any? { defaults.object(forKey: key(name, chosen)) }
        result.suggestNext = own(PreferenceKey.suggestNext) as? Bool ?? true
        result.arrowPages = own(PreferenceKey.arrowPages) as? Bool ?? true
        result.arraySpecialOnly = own(PreferenceKey.arraySpecialOnly) as? Bool ?? false
        result.arraySpecialHint = own(PreferenceKey.arraySpecialHint) as? Bool ?? true
        result.charsetScope = (own(PreferenceKey.charsetScope) as? Int)
            .flatMap { Charset.titles(for: chosen).indices.contains($0) ? $0 : nil } ?? 0
        result.reverseLookup = (own(PreferenceKey.reverseLookup) as? String).flatMap(InputMethod.init(rawValue:))
            .flatMap { reverseLookupSources(for: chosen).contains($0) ? $0 : nil }
        result.spaceAsPageDown = own(PreferenceKey.spaceAsPageDown) as? Bool
        result.smartLength = (own(PreferenceKey.smartLength) as? Int).flatMap(SmartLength.init(rawValue:))
        result.maxCodes = (own(PreferenceKey.maxCodes) as? Int).flatMap { (1...20).contains($0) ? $0 : nil }
        result.composeWhileTyping = own(PreferenceKey.composeWhileTyping) as? Bool
        result.clearOnError = own(PreferenceKey.clearOnError) as? Bool ?? true
        result.phoneticPunctuation = own(PreferenceKey.phoneticPunctuation) as? Bool ?? true
        result.phoneticKeyboard = (own(PreferenceKey.phoneticKeyboard) as? Int).flatMap(PhoneticKeyboard.init(rawValue:))
            ?? .standard
        result.fourCodeCommit = own(PreferenceKey.fourCodeCommit) as? Bool ?? false
        func choice<Value: RawRepresentable>(_ name: String) -> Value? where Value.RawValue == Int {
            (own(name) as? Int).flatMap(Value.init(rawValue:))
        }
        result.numericKeypad = choice(PreferenceKey.numericKeypad) ?? .numbers
        result.shiftDigit = choice(PreferenceKey.shiftDigit) ?? .capsOffSymbol
        result.shiftPunctuation = choice(PreferenceKey.shiftPunctuation) ?? .capsOffBase
        result.fullHalf = choice(PreferenceKey.fullHalf) ?? .halfWidth
        result.defaultInput = choice(PreferenceKey.defaultInput) ?? .chinese
        result.acceptNumbers = defaults.bool(forKey: "accept_number_index")
        result.acceptSymbols = defaults.bool(forKey: "accept_symbol_index")
        result.autoCommit = defaults.integer(forKey: "auto_commit")
        result.dayiTwoCode = own(PreferenceKey.dayiTwoCode) as? Bool ?? false
        result.dayiTwoCodeLiveList = own(PreferenceKey.dayiTwoCodeLiveList) as? Bool ?? true
        readNotices(into: &result, own)
        return result
    }

    static func englishShortcut(from defaults: UserDefaults, for method: InputMethod) -> EnglishShortcut {
        let value = defaults.string(forKey: stored(PreferenceKey.englishShortcut, method, defaults)) ?? ""
        return EnglishShortcut(rawValue: value) ?? .system
    }

    /// The shortcut of the chosen input method.
    static var englishShortcut: EnglishShortcut { englishShortcut(from: .standard, for: options.method) }
}

private extension EnglishShortcut {
    var title: String {
        switch self {
        case .system: return "「中／英」鍵（macOS Caps Lock）"
        case .eitherShift: return "左右 Shift 鍵"
        case .leftShift: return "左 Shift 鍵"
        case .rightShift: return "右 Shift 鍵"
        case .controlSpace: return "僅 Control–空白鍵"
        }
    }
}

/// A link to a bundled document. SwiftUI's Link did not open the file (#411), and it takes no Return key.
final class DocumentLink: NSButton {
    var document: URL?
    var open: (URL) -> Void = LicensePage.show

    convenience init(title: String, document: URL, open: @escaping (URL) -> Void) {
        self.init(frame: .zero)
        self.document = document
        self.open = open
        isBordered = false
        attributedTitle = NSAttributedString(string: title, attributes: [
            .foregroundColor: NSColor.linkColor, .font: NSFont.systemFont(ofSize: NSFont.systemFontSize)
        ])
        target = self
        action = #selector(follow)
    }

    @objc private func follow() {
        if let document { open(document) }
    }

    override func keyDown(with event: NSEvent) {
        // Return, Enter and Space.
        if [36, 76, 49].contains(event.keyCode) { performClick(nil) }
        else { super.keyDown(with: event) }
    }
}

struct DocumentLinkView: NSViewRepresentable {
    let title: String
    let document: URL
    let open: (URL) -> Void
    func makeNSView(context: Context) -> DocumentLink { DocumentLink(title: title, document: document, open: open) }
    func updateNSView(_ view: DocumentLink, context: Context) {}
}

/// A control for a key that is known only at run time. Give it the key as its id too.
private struct Stored<Value, Content: View>: View {
    @AppStorage private var value: Value
    private let content: (Binding<Value>) -> Content
    var body: some View { content($value) }
}

private extension Stored where Value == Bool {
    init(_ key: String, _ fallback: Bool, @ViewBuilder content: @escaping (Binding<Bool>) -> Content) {
        _value = AppStorage(wrappedValue: fallback, key)
        self.content = content
    }
}

private extension Stored where Value == String {
    init(_ key: String, _ fallback: String, @ViewBuilder content: @escaping (Binding<String>) -> Content) {
        _value = AppStorage(wrappedValue: fallback, key)
        self.content = content
    }
}

private extension Stored where Value == Int {
    init(_ key: String, _ fallback: Int, @ViewBuilder content: @escaping (Binding<Int>) -> Content) {
        _value = AppStorage(wrappedValue: fallback, key)
        self.content = content
    }
}

private extension Stored where Value: RawRepresentable, Value.RawValue == Int {
    init(_ key: String, _ fallback: Value, @ViewBuilder content: @escaping (Binding<Value>) -> Content) {
        _value = AppStorage(wrappedValue: fallback, key)
        self.content = content
    }
}

private extension Stored where Value: RawRepresentable, Value.RawValue == String {
    init(_ key: String, _ fallback: Value, @ViewBuilder content: @escaping (Binding<Value>) -> Content) {
        _value = AppStorage(wrappedValue: fallback, key)
        self.content = content
    }
}

struct SettingsForm: View {
    /// On the page of a method: its sections only, inside the form of that page.
    var fixed: InputMethod?
    var license = Bundle.main.url(forResource: "版權說明", withExtension: "md")
    var open: (URL) -> Void = LicensePage.show
    @AppStorage(PreferenceKey.method) private var method = InputMethod.phonetic
    @AppStorage(PreferenceKey.arrayExtensions) private var scope = ArrayScope.extA

    @AppStorage(DayiPreferences.addressSymbolsKey) private var dayiAddressSymbols = DayiPreferences().addressSymbols

    private var effectiveMethod: Binding<InputMethod> {
        // No 注音 table is preloaded, so the first installed one stands in.
        Binding(get: {
                    if let fixed { return fixed }
                    return Preferences.availableMethods.contains(method) ? method : Preferences.availableMethods.first ?? .phonetic
                }, set: { method = $0 })
    }

    /// The options that only some methods have, in the order of DIME 2.
    @ViewBuilder private func methodControls(_ method: InputMethod, _ values: Options) -> some View {
        if method == .phonetic {
            let punctuation = Preferences.key(PreferenceKey.phoneticPunctuation, method)
            Stored(punctuation, values.phoneticPunctuation) { on in
                Toggle(isOn: on) {
                    Text("注音標點符號")
                    Text("按 Shift 搭配符號鍵輸入中文標點，按反引號（`）開啟符號表。")
                }
            }.id(punctuation)
            let layout = Preferences.key(PreferenceKey.phoneticKeyboard, method)
            Stored(layout, values.phoneticKeyboard) { keyboard in
                Picker("鍵盤對應選擇", selection: keyboard) {
                    ForEach(PhoneticKeyboard.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }.id(layout)
        }
        if method == .cj || method == .dayi {
            let key = Preferences.key(PreferenceKey.maxCodes, method)
            Stored(key, values.maxCodes ?? (method == .cj ? 5 : 4)) { length in
                Picker("組字區最大長度", selection: length) {
                    ForEach(1...20, id: \.self) { Text("\($0)").tag($0) }
                }
            }.id(key)
        }
        // 行列40 has no 特別碼.
        if method == .array && scope != .array40 {
            let only = Preferences.key(PreferenceKey.arraySpecialOnly, method)
            Stored(only, values.arraySpecialOnly) { Toggle("僅接受輸入特別碼", isOn: $0) }.id(only)
            let hint = Preferences.key(PreferenceKey.arraySpecialHint, method)
            Stored(hint, values.arraySpecialHint) { Toggle("特別碼提示", isOn: $0) }.id(hint)
        }
        if method == .array && scope.isBig5 {
            let key = Preferences.key(PreferenceKey.fourCodeCommit, method)
            Stored(key, values.fourCodeCommit) { Toggle("打滿四碼自動上字", isOn: $0) }.id(key)
        }
        let clear = Preferences.key(PreferenceKey.clearOnError, method)
        Stored(clear, values.clearOnError) { Toggle("錯誤組字時清除字根", isOn: $0) }.id(clear)
    }

    @ViewBuilder private func smartLengthRow(_ method: InputMethod, _ values: Options) -> some View {
        let key = Preferences.key(PreferenceKey.smartLength, method)
        Stored(key, values.smartLength ?? (method == .phonetic ? SmartLength.sixteen : .eight)) { length in
            Picker("智慧選字保留長度", selection: length) {
                ForEach(SmartLength.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        }.id(key)
    }

    /// DIME 2 shows the length only with 智慧選字, and 提示聯想字詞 and 打字時同步組字 only without it.
    @ViewBuilder private func dependent(on mode: SelectionMode, _ method: InputMethod, _ values: Options) -> some View {
        if mode == .smart {
            smartLengthRow(method, values)
        } else {
            // 行列30 always lists while the user types, so DIME 2 hides the row (SettingsPageLayout.h, IsRowShown).
            if method != .array || scope == .array40 {
                let compose = Preferences.key(PreferenceKey.composeWhileTyping, method)
                Stored(compose, values.composeWhileTyping ?? (method == .array)) {
                    Toggle("打字時同步組字", isOn: $0)
                }.id(compose)
            }
            let key = Preferences.key(PreferenceKey.suggestNext, method)
            Stored(key, values.suggestNext) { suggest in
                Toggle(isOn: suggest) {
                    Text("提示聯想字詞")
                    Text("列出常接在後面的字詞，並學習您的習慣。")
                }
            }.id(key)
            reverseLookupRow(method, values)
        }
    }

    /// DIME 2 hides it with 智慧選字, so it is one of the dependent rows.
    @ViewBuilder private func reverseLookupRow(_ method: InputMethod, _ values: Options) -> some View {
        let key = Preferences.key(PreferenceKey.reverseLookup, method)
        Stored(key, values.reverseLookup?.rawValue ?? "") { source in
            Picker("反查輸入字根", selection: source) {
                Text("(無)").tag("")
                ForEach(Preferences.reverseLookupSources(for: method), id: \.self) { Text($0.title).tag($0.rawValue) }
            }
        }.id(key)
    }

    /// 行列 has its own picker with the same name. DIME 2 shows this one in 二碼模式 too.
    @ViewBuilder private func charsetRow(_ method: InputMethod, _ values: Options) -> some View {
        let titles = Charset.titles(for: method)
        if !titles.isEmpty {
            let key = Preferences.key(PreferenceKey.charsetScope, method)
            Stored(key, values.charsetScope) { scope in
                Picker(selection: scope) {
                    ForEach(titles.indices, id: \.self) { Text(titles[$0]).tag($0) }
                } label: {
                    Text("字集查詢範圍")
                    Text("小範圍不列罕用字")
                }
            }.id(key)
        }
    }

    @ViewBuilder private func pagingControls(_ method: InputMethod, _ values: Options) -> some View {
        let arrows = Preferences.key(PreferenceKey.arrowPages, method)
        let space = Preferences.key(PreferenceKey.spaceAsPageDown, method)
        Stored(arrows, values.arrowPages) { Toggle("以方向鍵換頁", isOn: $0) }.id(arrows)
        Stored(space, values.spacePages) { Toggle("以空白鍵換頁", isOn: $0) }.id(space)
    }

    /// 九宮格數字鍵盤 and Shift英數模式, which 二碼模式 does not use.
    @ViewBuilder private func keyControls(_ method: InputMethod, _ values: Options) -> some View {
        let keypad = Preferences.key(PreferenceKey.numericKeypad, method)
        Stored(keypad, values.numericKeypad) { choice in
            Picker("九宮格數字鍵盤", selection: choice) {
                ForEach(NumericKeypadMode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        }.id(keypad)
        let digit = Preferences.key(PreferenceKey.shiftDigit, method)
        Stored(digit, values.shiftDigit) { choice in
            Picker("Shift英數模式數字鍵行為", selection: choice) {
                ForEach(ShiftDigitMode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        }.id(digit)
        let punctuation = Preferences.key(PreferenceKey.shiftPunctuation, method)
        Stored(punctuation, values.shiftPunctuation) { choice in
            Picker("Shift英數模式其他符號鍵行為", selection: choice) {
                ForEach(ShiftPunctuationMode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        }.id(punctuation)
    }

    /// 全半形輸入模式 and 預設輸入模式, which 二碼模式 keeps.
    @ViewBuilder private func widthControls(_ method: InputMethod, _ values: Options) -> some View {
        let fullHalf = Preferences.key(PreferenceKey.fullHalf, method)
        Stored(fullHalf, values.fullHalf) { choice in
            Picker("全半形輸入模式", selection: choice) {
                ForEach(FullHalfMode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        }.id(fullHalf)
        let defaultInput = Preferences.key(PreferenceKey.defaultInput, method)
        Stored(defaultInput, values.defaultInput) { choice in
            Picker("預設輸入模式", selection: choice) {
                ForEach(DefaultInputMode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        }.id(defaultInput)
    }

    /// 二碼模式 and the options below it.
    @ViewBuilder private func inputControls(_ shown: InputMethod, _ values: Options, twoCode: Binding<Bool>) -> some View {
        let selectionKey = Preferences.key(PreferenceKey.selection, shown)
        if shown == .dayi {
            Toggle(isOn: twoCode) {
                Text("二碼模式")
                Text("輸入首碼和末碼就轉換。Enter 會學習送出的文字。")
            }
        }
        if shown == .dayi && twoCode.wrappedValue {
            let liveKey = Preferences.key(PreferenceKey.dayiTwoCodeLiveList, shown)
            Stored(liveKey, values.dayiTwoCodeLiveList) { live in
                Toggle(isOn: live) {
                    Text("即時選字")
                    Text("持續顯示候選字。關閉時按 ↓ 開啟候選字。")
                }
            }.id(liveKey)
            smartLengthRow(shown, values)
            charsetRow(shown, values)
        } else {
            Stored(selectionKey, values.selection) { mode in
                Picker("重碼選字方式", selection: mode) {
                    ForEach(SelectionMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                dependent(on: mode.wrappedValue, shown, values)
            }.id(selectionKey)
            keyControls(shown, values)
            pagingControls(shown, values)
            methodControls(shown, values)
            charsetRow(shown, values)
            if shown == .array {
                Picker(selection: $scope) {
                    ForEach(ArrayScope.allCases, id: \.self) { Text($0.title).tag($0) }
                } label: {
                    Text("字集查詢範圍")
                    Text("小範圍不列罕用字")
                }
            }
            if shown == .dayi {
                Toggle("地址鍵輸入符號", isOn: $dayiAddressSymbols)
            }
        }
    }

    var body: some View {
        if fixed != nil {
            sections
        } else {
            Form { sections }
                .formStyle(LimeFormStyle())
                .onChange(of: effectiveMethod.wrappedValue) { _ in FontChooser.closePanels() }
        }
    }

    @ViewBuilder private var sections: some View {
        let shown = effectiveMethod.wrappedValue
        // The values that the shown method has now, for the controls whose own key is not written yet.
        let values = Preferences.options(from: .standard, for: shown)
        let simplifiedKey = Preferences.key(PreferenceKey.simplified, shown)
        let shortcutKey = Preferences.key(PreferenceKey.englishShortcut, shown)
        let horizontalKey = Preferences.key(PreferenceKey.horizontal, shown)
        Section("輸入設定") {
                if fixed == nil {
                    Picker("輸入法", selection: effectiveMethod) {
                        ForEach(Preferences.availableMethods, id: \.self) { Text($0.title).tag($0) }
                    }
                    if !Preferences.availableMethods.contains(.dayi) {
                        Text("此資料庫不含大易碼表。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                // 二碼模式 comes first, and hides the options that it does not use, as in DIME 2.
                let twoCodeKey = Preferences.key(PreferenceKey.dayiTwoCode, shown)
                Stored(twoCodeKey, values.dayiTwoCode) { twoCode in
                    inputControls(shown, values, twoCode: twoCode)
                }.id(twoCodeKey)
                Stored(shortcutKey, Preferences.englishShortcut(from: .standard, for: shown)) { shortcut in
                    Picker("中英切換熱鍵", selection: shortcut) {
                        ForEach(EnglishShortcut.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Text(shortcut.wrappedValue == .system
                         ? "在 macOS 的鍵盤設定啟用 Caps Lock 切換輸入方式。"
                         : "Control–空白鍵須避開 macOS 的輸入方式快捷鍵。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }.id(shortcutKey)
                widthControls(shown, values)
                NoticeSettings(method: shown, values: values)
                Stored(simplifiedKey, values.simplified) { simplified in
                    Picker("輸出字元", selection: simplified) {
                        Text("不轉換").tag(false)
                        Text("繁轉簡").tag(true)
                    }
                }.id(simplifiedKey)
            }
            Section("聲音與通知") { SoundSettings(method: shown, values: values).id(shown) }
            Section("外觀設定") {
                Stored(horizontalKey, values.horizontal) { horizontal in
                    Toggle("橫向排列候選字", isOn: horizontal)
                }.id(horizontalKey)
                AppearanceRows(method: shown).id(shown)
            }
            if fixed == nil, let license {
                DocumentLinkView(title: "版權說明", document: license, open: open).fixedSize()
            }
    }
}

enum SettingsWindow {
    static var window: NSWindow?
    static var makeWindow: () -> NSWindow = { NSWindow(contentViewController: NSHostingController(rootView: AppView())) }
    /// macOS 14's cooperative activate() is refused to an input method, which is never the active application (#414).
    static var activate: () -> Void = { NSApp.activate(ignoringOtherApps: true) }

    static func show(_ tab: AppTab = .preferences) {
        AppSelection.shared.tab = tab
        if window == nil {
            let settings = makeWindow()
            settings.title = "LIME 設定"
            // The proportion of the iPad in landscape, as far as the screen allows.
            settings.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
            settings.titlebarAppearsTransparent = true
            settings.titleVisibility = .hidden
            settings.backgroundColor = .textBackgroundColor
            let screen = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1440, height: 900)
            let height = min(900, screen.height - 20)
            settings.setContentSize(NSSize(width: min(screen.width, max(840, height * 4 / 3)), height: height))
            settings.isReleasedWhenClosed = false
            settings.center()
            window = settings
        }
        activate()
        window?.makeKeyAndOrderFront(nil)
        // In front of the other applications' windows even if macOS does not activate LIME.
        window?.orderFrontRegardless()
    }
}

import AppKit
import LimeMacCore
import SwiftUI

enum PreferenceKey {
    static let method = "method"
    static let selection = "selectionMode"
    static let horizontal = "horizontalCandidates"
    static let arrayExtensions = "arrayExtensions"
    static let simplified = "simplifiedOutput"
    static let englishShortcut = "englishShortcut"
}

enum Preferences {
    static var availableMethods: [InputMethod] = [.phonetic, .array, .cj]
    static let selectionModes: [SelectionMode] = [.manual, .smart]

    static func availableMethod(_ method: InputMethod) -> InputMethod {
        availableMethods.contains(method) ? method : .phonetic
    }

    static var options: Options {
        let defaults = UserDefaults.standard
        var result = Options()
        result.method = availableMethod(InputMethod(rawValue: defaults.string(forKey: PreferenceKey.method) ?? "") ?? .phonetic)
        let legacyMode: SelectionMode = defaults.bool(forKey: "smart") ? .smart : .manual
        let mode = SelectionMode(rawValue: defaults.string(forKey: PreferenceKey.selection) ?? "") ?? legacyMode
        result.selection = selectionModes.contains(mode) ? mode : .manual
        result.horizontal = defaults.object(forKey: PreferenceKey.horizontal) as? Bool ?? true
        result.arrayScope = ArrayScope(rawValue: defaults.integer(forKey: PreferenceKey.arrayExtensions)) ?? .extA
        result.simplified = defaults.bool(forKey: PreferenceKey.simplified)
        result.dayi.addressSymbols = defaults.bool(forKey: DayiPreferences.addressSymbolsKey)
        return result
    }

    static var englishShortcut: EnglishShortcut {
        let value = UserDefaults.standard.string(forKey: PreferenceKey.englishShortcut) ?? ""
        return EnglishShortcut(rawValue: value) ?? .system
    }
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

private struct SettingsForm: View {
    @AppStorage(PreferenceKey.method) private var method = InputMethod.phonetic
    @AppStorage(PreferenceKey.selection) private var mode = Preferences.options.selection
    @AppStorage(PreferenceKey.horizontal) private var horizontal = true
    @AppStorage(PreferenceKey.arrayExtensions) private var scope = ArrayScope.extA
    @AppStorage(PreferenceKey.simplified) private var simplified = false
    @AppStorage(PreferenceKey.englishShortcut) private var shortcut = EnglishShortcut.system
    @AppStorage(DayiPreferences.addressSymbolsKey) private var dayiAddressSymbols = DayiPreferences().addressSymbols

    private var effectiveMethod: Binding<InputMethod> {
        Binding(get: { Preferences.availableMethod(method) }, set: { method = $0 })
    }

    var body: some View {
        Form {
            Section("輸入設定") {
                Text("開發版使用唯讀碼表，暫停記錄選字。").font(.footnote).foregroundStyle(.secondary)
                Picker("輸入法", selection: effectiveMethod) {
                    ForEach(Preferences.availableMethods, id: \.self) { Text($0.title).tag($0) }
                }
                if !Preferences.availableMethods.contains(.dayi) {
                    Text("此資料庫不含大易碼表。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Picker("重碼選字方式", selection: Binding(
                    get: { Preferences.selectionModes.contains(mode) ? mode : .manual },
                    set: { mode = $0 }
                )) {
                    ForEach(Preferences.selectionModes, id: \.self) { Text($0.title).tag($0) }
                }
                if effectiveMethod.wrappedValue == .array {
                    Picker("字集查詢範圍", selection: $scope) {
                        ForEach(ArrayScope.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
                if effectiveMethod.wrappedValue == .dayi {
                    Toggle("地址鍵輸入符號", isOn: $dayiAddressSymbols)
                }
                Picker("輸出字元", selection: $simplified) {
                    Text("不轉換").tag(false)
                    Text("繁轉簡").tag(true)
                }
                Picker("中英切換熱鍵", selection: $shortcut) {
                    ForEach(EnglishShortcut.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Text(shortcut == .system
                     ? "在 macOS 的鍵盤設定啟用 Caps Lock 切換輸入方式。"
                     : "Control–空白鍵須避開 macOS 的輸入方式快捷鍵。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("外觀設定") {
                Toggle("橫向排列候選字", isOn: $horizontal)
            }
        }
        .formStyle(.grouped)
        .frame(width: 470, height: 430)
    }
}

enum SettingsWindow {
    private static var window: NSWindow?

    static func show() {
        if window == nil {
            let settings = NSWindow(contentViewController: NSHostingController(rootView: SettingsForm()))
            settings.title = "LIME 設定"
            settings.styleMask = [.titled, .closable]
            settings.isReleasedWhenClosed = false
            settings.center()
            window = settings
        }
        if #available(macOS 14, *) { NSApp.activate() }
        else { NSApp.activate(ignoringOtherApps: true) }
        window?.makeKeyAndOrderFront(nil)
    }
}

import LimeMacCore
import SwiftUI

/// The rows of DIME 2 for sound, notices and emoji. Each input method has its own values.
private enum NoticeKey {
    static let errorSound = "doBeep"
    static let errorNotice = "doBeepNotify"
    static let candidateSound = "doBeepOnCandi"
    static let emoji = "emojiCandidate"
    static let shiftSwitches = "shiftSwitchesEnglish"
}

extension Preferences {
    static func readNotices(into result: inout Options, _ own: (String) -> Any?) {
        result.errorSound = own(NoticeKey.errorSound) as? Bool ?? true
        result.errorNotice = own(NoticeKey.errorNotice) as? Bool ?? true
        result.candidateSound = own(NoticeKey.candidateSound) as? Bool ?? false
        result.shiftSwitches = own(NoticeKey.shiftSwitches) as? Bool ?? true
        result.emoji = own(NoticeKey.emoji) as? Bool ?? false
    }
}

/// A switch of one input method. Give it the method as its id too.
private struct NoticeSwitch: View {
    @AppStorage private var on: Bool
    private let title: String
    private let detail: String?

    init(_ title: String, _ detail: String?, key: String, method: InputMethod, value: Bool) {
        _on = AppStorage(wrappedValue: value, Preferences.key(key, method))
        self.title = title
        self.detail = detail
    }

    var body: some View {
        Toggle(isOn: $on) {
            Text(title)
            if let detail { Text(detail) }
        }
    }
}

/// The switch of Shift and the row of DIME 2 for emoji in 輸入設定.
struct NoticeSettings: View {
    let method: InputMethod
    let values: Options

    var body: some View {
        NoticeSwitch("以 Shift 鍵切換中／英", "並顯示浮動中英切換視窗。", key: NoticeKey.shiftSwitches, method: method,
                     value: values.shiftSwitches)
            .id(Preferences.key(NoticeKey.shiftSwitches, method))
        NoticeSwitch("候選字包含表情符號", "列出相關的表情符號。", key: NoticeKey.emoji, method: method, value: values.emoji)
            .id(Preferences.key(NoticeKey.emoji, method))
    }
}

/// The group 聲音與通知 of DIME 2.
struct SoundSettings: View {
    let method: InputMethod
    let values: Options
    /// 二碼模式 has no 候選字提示音. The row follows its switch.
    @AppStorage private var twoCode: Bool

    init(method: InputMethod, values: Options) {
        self.method = method
        self.values = values
        _twoCode = AppStorage(wrappedValue: values.dayiTwoCode, Preferences.key(PreferenceKey.dayiTwoCode, method))
    }

    var body: some View {
        NoticeSwitch("錯誤提示音", "輸入錯誤字根時發出提示音", key: NoticeKey.errorSound, method: method, value: values.errorSound)
        NoticeSwitch("錯誤提示音顯示通知", "提示音發出時同時顯示桌面通知視窗", key: NoticeKey.errorNotice, method: method,
               value: values.errorNotice)
        if method == .dayi && !twoCode {
            NoticeSwitch("候選字提示音", "顯示候選字視窗時發出提示音", key: NoticeKey.candidateSound, method: method,
                   value: values.candidateSound)
        }
    }
}

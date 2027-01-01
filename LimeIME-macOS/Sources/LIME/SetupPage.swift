import AppKit
import Carbon
import LimeIME
import LimeMacCore
import SwiftUI

/// Whether LIME is an input source of the user, and whether it is the current one.
struct InputSource: Equatable {
    var isAdded = false
    var isCurrent = false

    static let identifier = "org.limeime.inputmethod.LIME"
    static var current: () -> InputSource = {
        var result = InputSource()
        result.isAdded = source() != nil
        if let now = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
           let pointer = TISGetInputSourceProperty(now, kTISPropertyInputSourceID) {
            result.isCurrent = Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String == identifier
        }
        return result
    }

    /// The enabled source. `false`: not those that are only installed.
    private static func source() -> TISInputSource? {
        let wanted = [kTISPropertyInputSourceID as String: identifier] as CFDictionary
        let list = TISCreateInputSourceList(wanted, false)?.takeRetainedValue() as? [TISInputSource]
        return list?.first
    }

    static func select() {
        if let source = source() { TISSelectInputSource(source) }
    }

    static func openKeyboardSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// The 設定 tab of the iPad: the first steps, with their state.
struct SetupPage: View {
    var license = Bundle.main.url(forResource: "版權說明", withExtension: "md")
    var methods: () -> [InputMethod] = { Preferences.enabledMethods }
    @State private var source = InputSource()
    @State private var installed: [InputMethod] = []
    private let poll = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section {
                VStack(spacing: 4) {
                    Text("萊姆輸入法").font(.largeTitle.bold())
                    Text("設定萊姆輸入法").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
            Section("1. 加入輸入方式") {
                status(source.isAdded, source.isAdded ? "萊姆輸入法已加入輸入方式" : "尚未加入萊姆輸入法")
                if !source.isAdded {
                    Text("打開系統設定的「鍵盤」，在「文字輸入方式」按「編輯…」，按「＋」，在「繁體中文」選「LIME」後按「加入」。")
                    Text("列表中沒有 LIME 時，請先登出再登入。").font(.footnote).foregroundStyle(.secondary)
                }
                Button("前往設定") { InputSource.openKeyboardSettings() }
            }
            Section("2. 安裝輸入法") {
                status(!installed.isEmpty, installed.isEmpty ? "尚未安裝任何輸入法"
                       : "已啟用：" + installed.map(\.title).joined(separator: "、"))
                Button(installed.isEmpty ? "安裝輸入法" : "管理輸入法") { AppSelection.shared.tab = .methods }
            }
            Section("3. 開始使用") {
                status(source.isCurrent, source.isCurrent ? "萊姆輸入法為目前輸入法" : "目前使用其他輸入法")
                if source.isAdded && !source.isCurrent {
                    Button("選用萊姆輸入法") {
                        InputSource.select()
                        source = InputSource.current()
                    }
                }
                Text("從選單列的輸入法選單選「LIME」，或用 macOS 切換輸入方式的快速鍵。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("版本", value: version)
                Link("使用手冊", destination: URL(string: "https://lime-ime.github.io/limeime/pages/index.html")!)
                Link("原始碼", destination: URL(string: "https://github.com/lime-ime/limeime")!)
                if let license {
                    DocumentLinkView(title: "版權說明", document: license, open: DocumentLink.openInViewer).fixedSize()
                }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: refresh)
        .onReceive(poll) { _ in refresh() }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "—") (\(info?["CFBundleVersion"] as? String ?? "—"))"
    }

    private func refresh() {
        let now = InputSource.current()
        if now != source { source = now }
        if methods() != installed { installed = methods() }
    }

    private func status(_ done: Bool, _ text: String) -> some View {
        Label(text, systemImage: done ? "checkmark.circle.fill" : "xmark.circle.fill")
            .foregroundStyle(done ? Color.green : Color.red)
    }
}

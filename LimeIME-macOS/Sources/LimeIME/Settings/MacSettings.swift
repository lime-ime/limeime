#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// What the input method gives to the settings views of the iPad. `MacSettingsHooks` (LIME) sets it.
public enum MacSettings {
    public static var database: () -> URL? = { nil }
    public static var supplied: () -> URL? = { nil }
    /// A copy of the first file at the second, without a read of the file that the input method types from.
    public static var clone: (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) }
    /// A write on a clone that takes the place of lime.db.
    public static var change: (@escaping (URL) throws -> Void, @escaping (Error?) -> Void) -> Void = { _, done in
        done(CocoaError(.fileNoSuchFile))
    }
    public static var message: (Error) -> String = { $0.localizedDescription }
    /// The tables that the Mac types with now. 行列 is there also with 行列40 alone.
    public static var available: () -> [String] = { [] }
    public static var activate: () -> Void = {}

    // 喜好設定, and the DIME options on the page of a method.
    public static var preferences: () -> AnyView = { AnyView(EmptyView()) }
    public static var methodOptions: (String) -> AnyView = { _ in AnyView(EmptyView()) }

    // 設定
    public static var inputSource: () -> (added: Bool, current: Bool) = { (false, false) }
    public static var selectInputSource: () -> Void = {}
    public static var openKeyboardSettings: () -> Void = {}
    public static var showLicense: () -> Void = {}

    // 資料庫. The text of a result is nil on success, except for a backup.
    public static var backup: (URL, @escaping (Error?) -> Void) -> Void = { _, done in done(nil) }
    /// A file that 還原 can take: true for a DIME backup, which is merged.
    public static var restoreIsMerge: (URL) throws -> Bool = { _ in false }
    public static var restore: (URL, @escaping (String) -> Void) -> Void = { _, done in done("") }
    public static var restoreDefault: (@escaping (String) -> Void) -> Void = { $0("") }
    public static var showSafetyBackups: () -> Void = {}
    public static var pendingNotice: () -> String? = { nil }
    public static var safetyBackups = 0
}

/// A .lime or .cin file that another app handed over. The Mac app takes no such files yet.
@MainActor var pendingLimeExternalImportURL: URL?

/// The open and save panels, in front of the application that types.
enum FilePanels {
    static func choose(_ extensions: [String] = [], _ chosen: @escaping (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        if !extensions.isEmpty { panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) } }
        MacSettings.activate()
        panel.begin { if $0 == .OK, let file = panel.url { chosen(file) } }
    }

    static func save(_ name: String, _ chosen: @escaping (URL) -> Void) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        MacSettings.activate()
        panel.begin { if $0 == .OK, let file = panel.url { chosen(file) } }
    }
}

// MARK: - The few names of UIKit that the shared views use

typealias UIColor = NSColor

extension NSColor {
    static var systemBackground: NSColor { .textBackgroundColor }
    static var secondarySystemBackground: NSColor {
        NSColor(name: nil) {
            $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 0.17, alpha: 1)
                : NSColor(srgbRed: 0xF2 / 255, green: 0xF2 / 255, blue: 0xF7 / 255, alpha: 1)
        }
    }
    static var systemGroupedBackground: NSColor { .secondarySystemBackground }
    static var systemGray6: NSColor { .secondarySystemBackground }
}

extension Color {
    init(uiColor: NSColor) { self.init(nsColor: uiColor) }
}

extension ToolbarPlacement {
    static var navigationBar: ToolbarPlacement { .automatic }
}

// MARK: - The settings app

/// The four tabs of the iPad. `tab` is 0 設定, 1 輸入法, 2 喜好設定, 3 資料庫.
public struct MacSettingsRoot: View {
    @Binding var tab: Int
    @StateObject private var navigation = NavigationManager()
    @StateObject private var setup = SetupImController()
    @StateObject private var methods = ManageImController()
    @StateObject private var related = ManageRelatedController()
    @StateObject private var relay = RelayActiveState()

    public init(tab: Binding<Int>) { _tab = tab }

    public var body: some View {
        HStack(spacing: 0) {
            LimeSidebar(tab: $tab)
            TabView(selection: $tab) {
                SetupTabView().tag(0)
                IMListView().tag(1)
                PreferencesTabView().tag(2)
                DBManagerView().tag(3)
            }
            .background(HiddenTabs())
            .clipped()
            .padding(.top, 36)
            .background(Color(nsColor: .textBackgroundColor))
        }
        .ignoresSafeArea()
        .font(.system(size: 17))
        .tint(SettingsTheme.accent)
        .toggleStyle(LimeSwitchStyle())
        .formStyle(LimeFormStyle())
        .disclosureGroupStyle(LimeDisclosureStyle())
        .labeledContentStyle(LimeLabeledStyle())
        .textFieldStyle(.plain)
        .environmentObject(navigation)
        .environmentObject(setup)
        .environmentObject(methods)
        .environmentObject(related)
        .environmentObject(relay)
        // A Mac has no keyboard that must be active before a word is edited.
        .onAppear { relay.markActive(fullAccess: true, pendingSync: 0) }
        .onChange(of: navigation.selectedTab) { selected in
            if selected != -1 { tab = selected }
            if selected != -1 { navigation.selectedTab = -1 }
        }
        .frame(minWidth: 840, minHeight: 560)
    }
}
#endif

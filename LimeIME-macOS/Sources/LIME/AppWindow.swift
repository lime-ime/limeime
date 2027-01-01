import LimeIME
import SwiftUI

/// The tabs of the iPad app.
enum AppTab: Int, CaseIterable {
    case setup, methods, preferences, database

    var title: String {
        switch self {
        case .setup: return "設定"
        case .methods: return ManagementWindow.methodsTab
        case .preferences: return "喜好設定"
        case .database: return ManagementWindow.databaseTab
        }
    }
}

final class AppSelection: ObservableObject {
    static let shared = AppSelection()
    @Published var tab = AppTab.setup
}

/// The settings app: the views of the iPad app in one window.
struct AppView: View {
    @ObservedObject var selection = AppSelection.shared

    var body: some View {
        MacSettingsRoot(tab: Binding(get: { selection.tab.rawValue },
                                     set: { selection.tab = AppTab(rawValue: $0) ?? selection.tab }))
    }
}

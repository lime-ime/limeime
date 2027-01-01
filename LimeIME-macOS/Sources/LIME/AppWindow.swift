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
    var symbol: String {
        switch self {
        case .setup: return "gearshape"
        case .methods: return "list.bullet"
        case .preferences: return "slider.horizontal.3"
        case .database: return "archivebox"
        }
    }
}

final class AppSelection: ObservableObject {
    static let shared = AppSelection()
    @Published var tab = AppTab.setup
}

/// The settings app: the iPad app in one window.
struct AppView: View {
    @ObservedObject var selection = AppSelection.shared

    var body: some View {
        TabView(selection: $selection.tab) {
            ForEach(AppTab.allCases, id: \.self) { tab in
                page(tab)
                    .tabItem { Label(tab.title, systemImage: tab.symbol) }
                    .tag(tab)
            }
        }
        .padding(12)
        .frame(minWidth: 620, minHeight: 640)
    }

    @ViewBuilder private func page(_ tab: AppTab) -> some View {
        switch tab {
        case .setup: SetupPage()
        case .methods: MethodsPage()
        case .preferences: SettingsForm()
        case .database: DatabasePage()
        }
    }
}

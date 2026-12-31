import AppKit
import SwiftUI

/// The window with the iPad pages 「輸入法」 and 「資料庫」.
enum ManagementWindow {
    static let title = "輸入法與資料庫"
    static let menuTitle = "輸入法與資料庫…"
    static let methodsTab = "輸入法"
    static let databaseTab = "資料庫"
    static var window: NSWindow?

    static func show() {
        if window == nil {
            let tabs = NSWindow(contentViewController: NSHostingController(rootView: ManagementTabs()))
            tabs.title = title
            tabs.styleMask = [.titled, .closable, .resizable]
            tabs.setContentSize(NSSize(width: 640, height: 600))
            tabs.isReleasedWhenClosed = false
            tabs.center()
            window = tabs
        }
        SettingsWindow.activate()
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }
}

struct ManagementTabs: View {
    var body: some View {
        TabView {
            MethodsPage().tabItem { Text(ManagementWindow.methodsTab) }
            DatabasePage().tabItem { Text(ManagementWindow.databaseTab) }
        }
        .padding(12)
        .frame(minWidth: 560, minHeight: 520)
    }
}

/// 「輸入法」 and 「資料庫」 of the settings window, as the input menu names them.
enum ManagementWindow {
    static let menuTitle = "輸入法與資料庫…"
    static let methodsTab = "輸入法"
    static let databaseTab = "資料庫"

    static func show() { SettingsWindow.show(.methods) }
}

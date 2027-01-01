import XCTest
import AppKit
import SwiftUI
@testable import LimeIME
@testable import LIME
@testable import LimeMacCore

/// The iPad settings app on the Mac (#443): its editing pages on a disposable lime.db, and the look of each page.
final class SettingsAppTests: Fixture {
    private let queue = DispatchQueue(label: "org.limeime.tests.settings-app")
    private let secureInput = LimeInputController.secureInput
    private let current = InputSource.current
    private var settings: [String: Any] = [:]
    private var domain = ""

    override func setUpWithError() throws {
        try super.setUpWithError()
        model = nil
        let seed = folder.appendingPathComponent("seed.db")
        try FileManager.default.copyItem(at: database, to: seed)
        domain = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
        settings = UserDefaults.standard.persistentDomain(forName: domain) ?? [:]
        LimeInputController.resetModes()
        LimeInputController.secureInput = { false }
        LimeInputController.load(seed: seed, directory: folder, queue: queue, failed: { XCTFail("not prepared") })
        wait("ready") { LimeInputController.database != nil }
        queue.sync {}
    }

    override func tearDownWithError() throws {
        queue.sync {}
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        UserDefaults.standard.setPersistentDomain(settings, forName: domain)
        InputSource.current = current
        LimeInputController.secureInput = secureInput
        LimeInputController.database = nil
        LimeInputController.seed = nil
        try super.tearDownWithError()
    }

    private func wait(_ what: String, _ done: () -> Bool) {
        let limit = Date().addingTimeInterval(120)
        while !done(), Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(done(), what)
    }

    private func finish(_ model: EditModel, _ action: (@escaping () -> Void) -> Void) {
        var done = false
        action { done = true }
        wait("written") { done }
        XCTAssertEqual(model.status, "")
    }

    private func write(_ model: EditModel, _ work: @escaping (URL) throws -> Void) {
        finish(model) { model.write(work, then: $0) }
    }

    /// Own table from a text file, then add, edit, search, delete and export.
    func testATableOfTheUserIsImportedEditedAndExported() throws {
        let model = EditModel()
        let file = folder.appendingPathComponent("own.cin")
        try "%ename Own\n%chardef begin\naa 甲\nbb 乙\n%chardef end\n".write(to: file, atomically: true, encoding: .utf8)
        finish(model) { model.importFile(file, table: "cj", preserveLearning: false, then: $0) }
        model.loadRecords("cj", query: "", byCode: true, page: 0)
        XCTAssertEqual(model.rows.map(\.word), ["甲", "乙"])

        write(model) { try MacEditing.save("cj", nil, code: "cc", word: "丙", in: $0) }
        model.loadRecords("cj", query: "cc", byCode: true, page: 0)
        XCTAssertEqual(model.total, 1)
        let row = try XCTUnwrap(model.rows.first)
        write(model) { try MacEditing.save("cj", row, code: "cd", word: "丁", in: $0) }
        model.loadRecords("cj", query: "丁", byCode: false, page: 0)
        XCTAssertEqual(model.rows.map(\.code), ["cd"])
        let edited = try XCTUnwrap(model.rows.first)
        write(model) { try MacEditing.delete("cj", edited, in: $0) }
        model.loadRecords("cj", query: "", byCode: true, page: 0)
        XCTAssertEqual(model.total, 2)

        write(model) { try MacEditing.setInfo("cj", "name", "自訂倉頡", in: $0) }
        model.loadInfo("cj")
        XCTAssertEqual(model.info["name"], "自訂倉頡")

        let text = folder.appendingPathComponent("out.lime")
        model.export("cj", asText: true, to: text)
        XCTAssertTrue(try String(contentsOf: text, encoding: .utf8).contains("甲"), model.status)
        let package = folder.appendingPathComponent("out.limedb")
        model.export("cj", asText: false, to: package)
        XCTAssertEqual(model.status, "匯出完成")

        // The package comes back into another method.
        finish(model) { model.importFile(package, table: "dayi", preserveLearning: false, then: $0) }
        model.loadRecords("dayi", query: "", byCode: true, page: 0)
        XCTAssertEqual(model.rows.map(\.word), ["甲", "乙"])
    }

    func testRelatedPhrasesAreEditedExportedAndCleared() throws {
        let model = EditModel()
        write(model) { try MacEditing.save(nil, first: "龘靐", next: "試用", in: $0) }
        model.loadPhrases(query: "龘靐", page: 0)
        XCTAssertEqual(model.phrases.map(\.next), ["試用"], model.status)
        let phrase = try XCTUnwrap(model.phrases.first)
        write(model) { try MacEditing.save(phrase, first: "龘靐", next: "量", in: $0) }
        model.loadPhrases(query: "龘靐", page: 0)
        XCTAssertEqual(model.phrases.map(\.next), ["量"])

        let package = folder.appendingPathComponent("related.limedb")
        model.export("related", asText: false, to: package)
        XCTAssertEqual(model.status, "匯出完成")
        let edited = try XCTUnwrap(model.phrases.first)
        write(model) { try MacEditing.delete(edited, in: $0) }
        model.loadPhrases(query: "龘靐", page: 0)
        XCTAssertEqual(model.total, 0)
        finish(model) { model.importFile(package, table: "related", preserveLearning: true, then: $0) }
        model.loadPhrases(query: "龘靐", page: 0)
        XCTAssertEqual(model.phrases.map(\.next), ["量"], "import")
        write(model) { try MacEditing.clearPhrases(in: $0) }
        model.loadPhrases(query: "龘靐", page: 0)
        XCTAssertEqual(model.total, 0)
    }

    func testTheWindowHasTheFourTabsOfTheIPad() {
        XCTAssertEqual(AppTab.allCases.map(\.title), ["設定", "輸入法", "喜好設定", "資料庫"])
    }

    func testOpeningTheAppShowsTheSetupUntilLIMEIsAdded() {
        let (make, activate) = (SettingsWindow.makeWindow, SettingsWindow.activate)
        defer { (SettingsWindow.makeWindow, SettingsWindow.activate, SettingsWindow.window) = (make, activate, nil) }
        SettingsWindow.window = nil
        SettingsWindow.makeWindow = { NSWindow() }
        SettingsWindow.activate = {}
        AppSelection.shared.tab = .database
        InputSource.current = { InputSource(isAdded: true, isCurrent: true) }
        Termination().opened(false)
        XCTAssertNil(SettingsWindow.window)
        InputSource.current = { InputSource() }
        Termination().opened(false)
        XCTAssertEqual(AppSelection.shared.tab, .setup)
        SettingsWindow.window?.orderOut(nil)
    }

    /// Pictures of each page, drawn off screen, into LIME_RENDER_DIR.
    func testPicturesOfThePages() throws {
        guard let path = ProcessInfo.processInfo.environment["LIME_RENDER_DIR"] else { throw XCTSkip("no folder") }
        let model = EditModel()
        let file = folder.appendingPathComponent("own.cin")
        try "%chardef begin\na 日\nb 月\nab 明\n%chardef end\n".write(to: file, atomically: true, encoding: .utf8)
        finish(model) { model.importFile(file, table: "cj", preserveLearning: false, then: $0) }
        write(model) { try MacEditing.save(nil, first: "萊姆", next: "輸入法", in: $0) }
        InputSource.current = { InputSource() }

        func picture<V: View>(_ name: String, _ view: V, height: CGFloat = 640) throws {
            let host = NSHostingView(rootView: view.background(Color(NSColor.windowBackgroundColor)))
            let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 640, height: height),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.orderFrontRegardless()
            RunLoop.main.run(until: Date().addingTimeInterval(1))
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            window.close()
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                .write(to: URL(fileURLWithPath: path).appendingPathComponent(name + ".png"))
        }
        for tab in AppTab.allCases {
            AppSelection.shared.tab = tab
            try picture("tab-\(tab.rawValue)", AppView(), height: tab == .methods ? 1500 : tab == .preferences ? 900 : 760)
        }
        try picture("records", RecordsPage(table: "cj", label: "倉頡"))
        try picture("phrases", PhrasesPage())
    }
}

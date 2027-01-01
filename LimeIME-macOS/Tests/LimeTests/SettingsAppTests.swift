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
        MacSettingsHooks.install()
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

    private func check<T>(_ result: Result<T, Error>, file: StaticString = #filePath, line: UInt = #line) {
        if case .failure(let error) = result { XCTFail(error.localizedDescription, file: file, line: line) }
    }

    private func write(_ name: String, _ text: String) throws -> URL {
        let file = folder.appendingPathComponent(name)
        try text.write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    /// The words that the typing code gives for a code, from the live lime.db.
    private func typed(_ method: InputMethod, _ code: String) throws -> String {
        let client = FakeClient()
        var options = Options()
        options.method = method
        options.suggestNext = false
        let live = try XCTUnwrap(LimeInputController.database)
        let model = try Model(file: live)
        XCTAssertTrue(model.availableInputMethods.contains(method), method.title)
        let document = Document(model: model, next: nil, options: options)
        for character in code { _ = document.handle(.character(character), client: client) }
        _ = document.handle(.space, client: client)
        if client.text.isEmpty { _ = document.handle(.space, client: client) }
        return client.text
    }

    /// 自建 takes a .lime and a .cin file of the user, as on the iPad, and types with them.
    @MainActor func testTheOwnTableTakesALimeAndACinFile() async throws {
        let setup = SetupImController(), manage = ManageImController()
        let lime = try write("own.lime", "@version@|test\nqa|甲\nq1|乙\n")
        check(await setup.importTxtFile(url: lime, tableName: "custom"))
        var list = await manage.loadIMList()
        XCTAssertTrue(list.contains { $0.tableNick == "custom" })
        XCTAssertEqual(try typed(.custom, "qa"), "甲")
        XCTAssertEqual(try typed(.custom, "q1"), "乙")

        let cin = try write("own.cin", "%ename Own\n%selkey 1234567890\n%endkey ;\n%keyname begin\nz 重\nx 難\n; 分\n%keyname end\n%chardef begin\nzx 丙\nz; 丁\n%chardef end\n")
        check(await setup.importTxtFile(url: cin, tableName: "custom"))
        XCTAssertEqual(try typed(.custom, "zx"), "丙")
        XCTAssertEqual(try typed(.custom, "z;"), "丁")

        await manage.setIMEnabled(imName: "custom", enabled: false)
        list = await manage.loadIMList()
        XCTAssertEqual(list.first { $0.tableNick == "custom" }?.enabled, false)
    }

    /// A table of each method that DIME does not have can be imported and typed.
    @MainActor func testEveryOtherTableOfTheIPadCanBeTyped() async throws {
        let setup = SetupImController()
        for method in InputMethod.allCases where method.followsLime {
            let code = method == .array10 ? "12" : "ab"
            let file = try write("\(method.rawValue).lime", "@version@|test\n\(code)|甲\n")
            check(await setup.importTxtFile(url: file, tableName: method.rawValue))
            XCTAssertEqual(try typed(method, code), "甲", method.title)
        }
    }

    /// Own table, then add, edit, search, delete and export.
    @MainActor func testATableOfTheUserIsImportedEditedAndExported() async throws {
        let setup = SetupImController(), manage = ManageImController()
        let file = try write("own.cin", "%ename Own\n%chardef begin\naa 甲\nbb 乙\n%chardef end\n")
        check(await setup.importTxtFile(url: file, tableName: "cj"))
        func records(_ query: String, byCode: Bool = true, table: String = "cj") async -> [LimeRecord] {
            await manage.loadRecords(table: table, query: query, searchByCode: byCode, page: 0).records
        }
        var rows = await records("")
        XCTAssertEqual(rows.map(\.word), ["甲", "乙"])
        check(await manage.addRecord(table: "cj", code: "cc", word: "丙"))
        rows = await records("cc")
        let row = try XCTUnwrap(rows.first)
        check(await manage.updateRecord(table: "cj", id: row.id, old: row, code: "cd", word: "丁"))
        rows = await records("丁", byCode: false)
        XCTAssertEqual(rows.map(\.code), ["cd"])
        let edited = try XCTUnwrap(rows.first)
        check(await manage.deleteRecord(table: "cj", id: edited.id, old: edited))
        let count = await manage.countRecords(table: "cj")
        XCTAssertEqual(count, 2)
        check(await manage.updateIMMetadataField(tableNick: "cj", field: "name", value: "自訂倉頡"))
        let info = await manage.info("cj")
        XCTAssertEqual(info.getImConfig("cj", "name"), "自訂倉頡")

        let text = await setup.exportIMAsText(tableNick: "cj")
        XCTAssertTrue(try String(contentsOf: XCTUnwrap(text), encoding: .utf8).contains("甲"))
        let exported = await setup.exportIMAsLimedb(tableNick: "cj")
        // The package comes back into another method.
        let package = try XCTUnwrap(exported)
        check(await setup.importDBFile(url: package, tableName: "dayi"))
        rows = await records("", table: "dayi")
        XCTAssertEqual(rows.map(\.word), ["甲", "乙"])
    }

    @MainActor func testRelatedPhrasesAreEditedExportedAndCleared() async throws {
        let manage = ManageRelatedController(), setup = SetupImController()
        func phrases() async -> [Related] { await manage.loadRelated(query: "龘靐", page: 0).phrases }
        check(await manage.addRelated(parentWord: "龘靐", childWord: "試用"))
        var found = await phrases()
        XCTAssertEqual(found.map(\.childWord), ["試用"])
        let phrase = try XCTUnwrap(found.first)
        check(await manage.updateRelated(id: phrase.id, old: phrase, parentWord: "龘靐", childWord: "量"))
        found = await phrases()
        XCTAssertEqual(found.map(\.childWord), ["量"])
        let exported = await setup.exportRelatedAsLimedb()
        let package = try XCTUnwrap(exported)
        let edited = try XCTUnwrap(found.first)
        check(await manage.deleteRelated(id: edited.id, old: edited))
        found = await phrases()
        XCTAssertEqual(found.count, 0)
        check(await setup.importRelated(url: package))
        found = await phrases()
        XCTAssertEqual(found.map(\.childWord), ["量"])
        check(await manage.clearRelated())
        found = await phrases()
        XCTAssertEqual(found.count, 0)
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
    }
}

/*
 *
 *  *
 *  **    Copyright 2026, The LimeIME Open Source Project
 *  **
 *  **    Project Url: http://github.com/lime-ime/limeime/
 *  **
 *  **    This program is free software: you can redistribute it and/or modify
 *  **    it under the terms of the GNU General Public License as published by
 *  **    the Free Software Foundation, either version 3 of the License, or
 *  **    (at your option) any later version.
 *  *
 *  **    This program is distributed in the hope that it will be useful,
 *  **    but WITHOUT ANY WARRANTY; without even the implied warranty of
 *  **    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 *  **    GNU General Public License for more details.
 *  *
 *  **    You should have received a copy of the GNU General Public License
 *  **    along with this program.  If not, see <http://www.gnu.org/licenses/>.
 *  *
 *
 */

// SetupDetectionTest.swift

import SwiftUI
import XCTest
@testable import LimeIME

final class SetupDetectionTest: XCTestCase {
    func testFullAccessBannerStateIncludesActiveNoFullAccessCase() {
        XCTAssertEqual(SetupDetection.fullAccessBannerState(keyboardEnabled: false,
                                                            faConfirmedOn: true,
                                                            activeThisSession: true),
                       .notEnabled)
        XCTAssertEqual(SetupDetection.fullAccessBannerState(keyboardEnabled: true,
                                                            faConfirmedOn: false,
                                                            activeThisSession: false),
                       .enabledNoFullAccess)
        XCTAssertEqual(SetupDetection.fullAccessBannerState(keyboardEnabled: true,
                                                            faConfirmedOn: false,
                                                            activeThisSession: true),
                       .activeNoFullAccess)
        XCTAssertEqual(SetupDetection.fullAccessBannerState(keyboardEnabled: true,
                                                            faConfirmedOn: true,
                                                            activeThisSession: true),
                       .fullyEnabled)
    }

    func testActiveKeyboardBannerHiddenWhenKeyboardNotEnabled() {
        XCTAssertEqual(SetupDetection.activeKeyboardBannerState(keyboardEnabled: false,
                                                               activeThisSession: true,
                                                               probePending: true),
                       .hidden)
    }

    func testActiveKeyboardBannerChecksWhileProbeIsPending() {
        XCTAssertEqual(SetupDetection.activeKeyboardBannerState(keyboardEnabled: true,
                                                               activeThisSession: false,
                                                               probePending: true),
                       .checking)
    }

    func testActiveKeyboardBannerNotActiveAfterProbeResolvesWithoutPing() {
        XCTAssertEqual(SetupDetection.activeKeyboardBannerState(keyboardEnabled: true,
                                                               activeThisSession: false,
                                                               probePending: false),
                       .notActive)
    }

    func testActiveKeyboardBannerActiveRequiresActiveKeyboard() {
        XCTAssertEqual(SetupDetection.activeKeyboardBannerState(keyboardEnabled: true,
                                                               activeThisSession: true,
                                                               probePending: false),
                       .active)
    }

    func testForcedKeyboardEnabledLaunchArgument() {
        XCTAssertTrue(SetupDetection.forceKeyboardEnabled(arguments: [
            "LimeIME",
            "-limeUITestForceKeyboardEnabled",
            "1"
        ]))
        XCTAssertFalse(SetupDetection.forceKeyboardEnabled(arguments: [
            "LimeIME",
            "-limeUITestForceKeyboardEnabled",
            "0"
        ]))
    }

    func testKeyboardEnabledUsesAppleKeyboardsBundleIdsOnly() {
        XCTAssertTrue(SetupDetection.keyboardEnabled(appleKeyboards: [
            "zh-Hant",
            "org.limeime.LimeKeyboard"
        ]))
        XCTAssertFalse(SetupDetection.keyboardEnabled(appleKeyboards: [
            "zh-Hant",
            "en_US"
        ]))
        XCTAssertTrue(SetupDetection.keyboardEnabled(appleKeyboards: [],
                                                     forceEnabled: true))
    }
}

/// After an import, the import page calls the LIME keyboard for a moment so that it takes the new table.
@MainActor
final class ImportPageKeyboardTest: XCTestCase {
    private final class Tables: @unchecked Sendable {
        private let lock = NSLock()
        private var names: Set<String>
        init(_ names: Set<String>) { self.names = names }
        /// The real page is on the screen before the database answers.
        func read() -> Set<String> {
            Thread.sleep(forTimeInterval: 0.4)
            return lock.withLock { names }
        }
        func add(_ name: String) { lock.withLock { _ = names.insert(name) } }
    }

    private var window: UIWindow?
    private var token: NSObjectProtocol?
    private var calls = 0
    private var storedList: Any?

    override func setUp() async throws {
        storedList = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier!)?["AppleKeyboards"]
    }

    override func tearDown() async throws {
        if let token { NotificationCenter.default.removeObserver(token) }
        window?.endEditing(true)
        window?.isHidden = true
        window = nil
        UserDefaults.standard.removeObject(forKey: "AppleKeyboards")
        if let storedList { UserDefaults.standard.set(storedList, forKey: "AppleKeyboards") }
    }

    /// The keyboard would cover the import buttons, and a tap on them would do nothing.
    func testOpeningTheImportPageDoesNotCallTheKeyboard() async throws {
        let tables = Tables(["phonetic"])
        try await open(tables, keyboards: ["en_US", "org.limeime.keyboard"])
        XCTAssertEqual(calls, 0, "the keyboard comes although nothing was imported")
    }

    func testImportCallsTheKeyboardOnce() async throws {
        for before in [Set<String>(), ["phonetic"]] {
            calls = 0
            let tables = Tables(before)
            let manager = try await open(tables, keyboards: ["en_US", "org.limeime.keyboard"])
            calls = 0
            tables.add("cj")
            manager.refreshInstalledTables()
            try await wait("the new table, before: \(before)") { manager.installedTables.contains("cj") }
            XCTAssertEqual(manager.tableChanges, 1, "before: \(before)")
            try await wait("the call of the keyboard, before: \(before)") { self.calls > 0 }
            try await Task.sleep(nanoseconds: 500_000_000)
            XCTAssertEqual(calls, 1, "before: \(before)")
        }
    }

    /// Another keyboard cannot take the table.
    func testImportDoesNotCallAnotherKeyboard() async throws {
        let tables = Tables(["phonetic"])
        let manager = try await open(tables, keyboards: ["en_US"])
        tables.add("cj")
        manager.refreshInstalledTables()
        try await wait("the new table") { manager.installedTables == ["phonetic", "cj"] }
        try await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertEqual(calls, 0)
    }

    private func wait(_ what: String, line: UInt = #line, until isDone: () -> Bool) async throws {
        let end = Date().addingTimeInterval(20)
        while !isDone() {
            guard Date() < end else { return XCTFail("no result after 20 s: \(what)", line: line) }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    @discardableResult
    private func open(_ tables: Tables, keyboards: [String]) async throws -> IMDownloadManager {
        UserDefaults.standard.set(keyboards, forKey: "AppleKeyboards")
        let inSystem = UserDefaults(suiteName: ".GlobalPreferences")?.array(forKey: "AppleKeyboards") as? [String] ?? []
        if !SetupDetection.keyboardEnabled(appleKeyboards: keyboards), SetupDetection.keyboardEnabled(appleKeyboards: inSystem) {
            throw XCTSkip("LIME is switched on in this simulator")
        }
        try await wait("the active app") { UIApplication.shared.applicationState == .active }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let manager = IMDownloadManager { tables.read() }
        let page = IMInstallView(downloadManager: manager)
            .environmentObject(SetupImController(progress: ProgressManager()))
            .environmentObject(ManageRelatedController())
        window?.isHidden = true
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: page)
        self.window = window
        if let token { NotificationCenter.default.removeObserver(token) }
        token = NotificationCenter.default.addObserver(forName: UITextField.textDidBeginEditingNotification,
                                                       object: nil, queue: nil) { [weak self, weak window] note in
            MainActor.assumeIsolated {
                if let window, (note.object as? UITextField)?.window === window { self?.calls += 1 }
            }
        }
        window.makeKeyAndVisible()
        try await wait("the first reading") { manager.knowsTables }
        try await wait("the window of the page") { window.isKeyWindow }
        // Both readings, of the manager and of the page, are over then, and a keyboard would have been called.
        try await Task.sleep(nanoseconds: 1_500_000_000)
        XCTAssertEqual(manager.tableChanges, 0)
        return manager
    }
}

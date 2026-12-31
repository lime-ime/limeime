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
    /// The database of the page. The first readings get their answer only after `answer()`: the real page, too, is on
    /// the screen before the database answers.
    private final class Tables: @unchecked Sendable {
        private let lock = NSCondition()
        private var names: Set<String>
        private var answers = false
        init(_ names: Set<String>) { self.names = names }
        func read() -> Set<String> {
            lock.withLock {
                while !answers { lock.wait() }
                return names
            }
        }
        func answer() { lock.withLock { answers = true; lock.broadcast() } }
        func add(_ name: String) { lock.withLock { _ = names.insert(name) } }
    }

    private struct NoResult: Error { let what: String }

    private var window: UIWindow?
    private var token: NSObjectProtocol?
    private var calls = 0
    /// How often the page saw other tables. A call of the keyboard starts in the same update of the page.
    private var updates = 0
    private var storedList: Any?

    override func setUp() async throws {
        storedList = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier!)?["AppleKeyboards"]
    }

    override func tearDown() async throws {
        waitForFirstStarts()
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
            let tables = Tables(before)
            let manager = try await open(tables, keyboards: ["en_US", "org.limeime.keyboard"])
            XCTAssertEqual(calls, 0, "before: \(before)")
            tables.add("cj")
            manager.refreshInstalledTables()
            try await wait("the new table, before: \(before)") { manager.installedTables.contains("cj") }
            XCTAssertEqual(manager.tableChanges, 1, "before: \(before)")
            try await wait("the call of the keyboard, before: \(before)") { self.calls > 0 }
            try await letThePageWork()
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
        try await wait("the page with the new table") { self.updates == 2 }
        try await letThePageWork()
        XCTAssertEqual(calls, 0)
    }

    /// The time is long because a busy machine can hold back the readings, which have the priority `.background`.
    private func wait(_ what: String, until isDone: () -> Bool) async throws {
        let end = Date().addingTimeInterval(120)
        while !isDone() {
            guard Date() < end else { throw NoResult(what: "\(what), after 120 s") }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    /// Counts turns of the main thread, on which the page calls the keyboard, so a slow machine gets more time.
    private func letThePageWork() async throws {
        for _ in 0..<30 {
            try await Task.sleep(nanoseconds: 50_000_000)
            await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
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
        calls = 0
        updates = 0
        let page = IMInstallView(onRefresh: { [weak self] in self?.updates += 1 }, downloadManager: manager)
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
        defer { tables.answer() }
        try await wait("the window of the page") { window.isKeyWindow }
        try await letThePageWork()
        tables.answer()
        try await wait("the readings of the manager and of the page") { manager.finishedReadings >= 2 }
        let isFilled = !manager.installedTables.isEmpty
        try await wait("the page with its first tables") { self.updates == (isFilled ? 1 : 0) }
        try await letThePageWork()
        XCTAssertEqual(manager.tableChanges, 0)
        return manager
    }
}

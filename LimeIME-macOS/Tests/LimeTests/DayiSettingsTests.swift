import AppKit
import SwiftUI
import XCTest
@testable import LIME
@testable import LimeMacCore

final class DayiSettingsTests: Fixture {
    @MainActor
    func testSettingsAcrossProcesses() throws {
        let env = ProcessInfo.processInfo.environment
        let phase = env["LIME_TEST_PHASE"] ?? "single"
        let suite = "org.limeime.tests.dayi." + (env["LIME_TEST_SUITE"] ?? UUID().uuidString)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            if phase == "single" || phase == "clear" { defaults.removePersistentDomain(forName: suite) }
        }
        let previous = Preferences.availableMethods
        defer { Preferences.availableMethods = previous }
        let reader = try Model(file: database)
        Preferences.availableMethods = reader.availableInputMethods
        if phase == "single" || phase == "write" {
            XCTAssertFalse(Preferences.options(from: defaults).dayi.addressSymbols)
            defaults.set("dayi", forKey: PreferenceKey.method)
            defaults.set("smart", forKey: PreferenceKey.selection)
            defaults.set(true, forKey: DayiPreferences.addressSymbolsKey)
        }
        let options = Preferences.options(from: defaults)
        XCTAssertEqual(options.method, .dayi)
        XCTAssertEqual(options.selection, .smart)
        XCTAssertEqual(options.dayi.addressSymbols, phase != "clear")
        let doc = LimeMacCore.Document(model: reader, next: nil, options: options)
        let host = TestHost()
        XCTAssertTrue(doc.handle(.dayiAddress(.backslash), client: host.makeClient()))
        XCTAssertEqual(host.text, phase == "clear" ? "鎮" : "；")
        print("PREFERENCE", ProcessInfo.processInfo.processIdentifier, phase, suite, options.method, options.selection, host.text)
        if let directory = env["LIME_SETTINGS_RENDER_DIR"] {
            _ = NSApplication.shared
            let view = NSHostingView(rootView: SettingsForm().defaultAppStorage(defaults))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 540),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
            view.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("settings-" + phase + ".png"))
            XCTAssertFalse(window.isVisible)
        }
        if phase == "read" { defaults.set(false, forKey: DayiPreferences.addressSymbolsKey) }
        XCTAssertTrue(defaults.synchronize())
    }
}

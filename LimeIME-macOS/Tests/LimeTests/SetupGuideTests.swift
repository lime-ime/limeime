import AppKit
import LimeIME
import SwiftUI
import XCTest
@testable import LIME

/// The setup guide of a new installation: when the installer brings it up, and what it shows.
final class SetupGuideTests: XCTestCase {
    /// The installer script with stand-ins for the commands that act on the Mac. The answer: the programs that it opens.
    private func install(user: String, running: Bool) throws -> String {
        try XCTSkipIf(FileManager.default.fileExists(atPath: "/Library/Input Methods/LIME.app"), "an installed LIME")
        let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("postinstall-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = folder.appendingPathComponent("log")
        let stubs = ["stat": "echo '\(user)'", "dscl": "echo 'NFSHomeDirectory: \(folder.path)'",
                     "pkill": "exit 1", "pgrep": running ? "exit 0" : "exit 1", "id": "echo 501", "sleep": "exit 0",
                     "sudo": "exit 0", "launchctl": "echo \"$@\" >> '\(log.path)'"]
        for (name, body) in stubs {
            let file = folder.appendingPathComponent(name)
            try "#!/bin/sh\n\(body)\n".write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [package.appendingPathComponent("Installer/postinstall").path, "p", "/", "/"]
        process.environment = ["PATH": folder.path + ":/usr/bin:/bin"]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return ((try? String(contentsOf: log, encoding: .utf8)) ?? "")
            .split(separator: "\n").filter { $0.contains(" open ") }.joined(separator: "\n")
    }

    func testTheInstallerOpensLIMEOnceAndOnlyForASignedInUser() throws {
        let opened = try install(user: "someone", running: false)
        XCTAssertTrue(opened.hasSuffix("open -g /Library/Input Methods/LIME.app"), opened)
        XCTAssertEqual(try install(user: "someone", running: true), "")
        XCTAssertEqual(try install(user: "root", running: false), "")
    }

    func testAStartShowsTheGuideOnlyBeforeLIMEIsAddedAndAReopenAlways() {
        let (make, activate, current) = (SettingsWindow.makeWindow, SettingsWindow.activate, InputSource.current)
        defer {
            SettingsWindow.window?.orderOut(nil)
            (SettingsWindow.makeWindow, SettingsWindow.activate, SettingsWindow.window) = (make, activate, nil)
            InputSource.current = current
        }
        SettingsWindow.window = nil
        SettingsWindow.makeWindow = { NSWindow() }
        SettingsWindow.activate = {}
        InputSource.current = { InputSource(isAdded: true) }
        Termination().opened(false)
        XCTAssertNil(SettingsWindow.window)
        _ = Termination().applicationShouldHandleReopen(NSApplication.shared, hasVisibleWindows: false)
        XCTAssertNotNil(SettingsWindow.window)
        SettingsWindow.window?.orderOut(nil)
        SettingsWindow.window = nil
        InputSource.current = { InputSource() }
        AppSelection.shared.tab = .database
        Termination().opened(false)
        XCTAssertNotNil(SettingsWindow.window)
        XCTAssertEqual(AppSelection.shared.tab, .setup)
    }

    /// Pictures of the guide in its states, drawn off screen, into SETUP_RENDER, for a person to look at.
    func testPicturesOfTheGuide() throws {
        guard let path = ProcessInfo.processInfo.environment["SETUP_RENDER"] else { throw XCTSkip("no folder") }
        _ = NSApplication.shared
        let source = MacSettings.inputSource
        defer { MacSettings.inputSource = source }
        for (name, state) in [("1-new", (false, false)), ("2-added", (true, false)), ("3-selected", (true, true))] {
            MacSettings.inputSource = { state }
            let host = NSHostingView(rootView: MacSettingsRoot(tab: .constant(0)))
            let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 840, height: 720),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.orderFrontRegardless()
            RunLoop.main.run(until: Date().addingTimeInterval(2))
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            window.close()
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                .write(to: URL(fileURLWithPath: path).appendingPathComponent("lime-setup-\(name).png"))
        }
    }
}

import XCTest
import LimeMacCore

/// #454: LIME is listed in Input Sources right after the package.
final class InputSourceRegistrationTests: XCTestCase {
    private let app = URL(fileURLWithPath: "/Library/Input Methods/LIME.app")

    func testRegisterOptionRegistersTheApp() {
        var registered: [URL] = []
        let status = InputSourceRegistration.run(["LIME", "--register"], bundle: app) { registered.append($0); return 0 }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(registered, [app])
        XCTAssertEqual(InputSourceRegistration.run(["LIME", "--register"], bundle: app) { _ in -50 }, 1)
    }

    func testANormalStartRegistersNothing() {
        XCTAssertNil(InputSourceRegistration.run(["LIME"], bundle: app) { _ in XCTFail("registered"); return 0 })
    }

    private let register =
        "env /Library/Input Methods/LIME.app/Contents/MacOS/LIME --register\n" +
        "launchctl asuser 501 sudo -u someone /Library/Input Methods/LIME.app/Contents/MacOS/LIME --register\n"
    private let start =
        "launchctl asuser 501 sudo -u someone open -g /Library/Input Methods/LIME.app --args --background\n"

    func testPostinstallRegistersAsRootAndAsTheSignedInUser() throws {
        XCTAssertEqual(try postinstall(running: true), register + start)
    }

    func testPostinstallRestartsTheInputMethodAgentWhenLIMEWasNotRunning() throws {
        XCTAssertEqual(try postinstall(running: false),
                       register + "launchctl asuser 501 sudo -u someone killall imklaunchagent\n" + start)
    }

    /// The real postinstall, with the system commands replaced by stubs that only write what they were asked.
    /// `pkill` succeeds when LIME was running.
    private func postinstall(running: Bool) throws -> String {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let log = work.appendingPathComponent("log")
        let stubs = ["stat": "echo someone", "id": "echo 501", "dscl": "true", "pkill": "\(running)", "pgrep": "false",
                     "env": "echo \"env $*\" >> \"$LOG\"",
                     "launchctl": "echo \"launchctl $*\" >> \"$LOG\""]
        for (name, body) in stubs {
            let file = work.appendingPathComponent(name)
            try "#!/bin/sh\n\(body)\n".write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Installer/postinstall").standardizedFileURL
        let run = Process()
        run.executableURL = URL(fileURLWithPath: "/bin/bash")
        run.arguments = [script.path, "package", "/Library/Input Methods", "/"]
        run.environment = ["PATH": work.path + ":/usr/bin:/bin", "LOG": log.path]
        try run.run()
        run.waitUntilExit()
        XCTAssertEqual(run.terminationStatus, 0)
        return try String(contentsOf: log, encoding: .utf8)
    }
}

import XCTest

final class BuildScriptTests: XCTestCase {
    func testBuildStopsWithoutTheModelDatabase() throws {
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../scripts/build_macos.sh").standardizedFileURL
        let run = Process(), errors = Pipe()
        run.executableURL = URL(fileURLWithPath: "/bin/bash")
        run.arguments = [script.path]
        var environment = ProcessInfo.processInfo.environment
        environment["LIME7_MODEL"] = "/nonexistent"
        run.environment = environment
        run.standardError = errors
        run.standardOutput = Pipe()
        try run.run()
        let text = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        run.waitUntilExit()
        XCTAssertNotEqual(run.terminationStatus, 0)
        XCTAssertTrue(text.contains("lime.db is missing"), text)
    }
}

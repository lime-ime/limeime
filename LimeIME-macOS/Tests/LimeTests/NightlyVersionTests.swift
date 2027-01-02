import XCTest
@testable import LimeIME

/// GitHub 474: a nightly says "(nightly build) " before the version that the user sees.
final class NightlyVersionTests: XCTestCase {
    private let package = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// Runs ci_pre_xcodebuild.sh on a copy of Info.plist and returns the plist that the build would use.
    private func built(_ environment: [String: String]) throws -> [String: Any] {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent("lime-nightly-" + UUID().uuidString)
        defer { try? files.removeItem(at: folder) }
        let scripts = folder.appendingPathComponent("ci_scripts")
        try files.createDirectory(at: scripts, withIntermediateDirectories: true)
        let plist = folder.appendingPathComponent("Info.plist")
        try files.copyItem(at: package.appendingPathComponent("Info.plist"), to: plist)
        let script = scripts.appendingPathComponent("ci_pre_xcodebuild.sh")
        try files.copyItem(at: package.appendingPathComponent("ci_scripts/ci_pre_xcodebuild.sh"), to: script)
        let run = Process()
        run.executableURL = URL(fileURLWithPath: "/bin/sh")
        run.arguments = [script.path]
        run.environment = environment
        try run.run()
        run.waitUntilExit()
        XCTAssertEqual(run.terminationStatus, 0)
        let read = try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil)
        return try XCTUnwrap(read as? [String: Any])
    }

    func testNightlyArchiveShowsTheLabelAndKeepsNumbers() throws {
        let info = try built(["CI_XCODEBUILD_ACTION": "archive", "CI_XCODE_SCHEME": "LIME-macOS", "CI_BUILD_NUMBER": "5"])
        let version = try XCTUnwrap(info["CFBundleShortVersionString"] as? String)
        XCTAssertNil(version.rangeOfCharacter(from: CharacterSet(charactersIn: "0123456789.").inverted))
        XCTAssertEqual(info["CFBundleVersion"] as? String, "5")
        XCTAssertEqual(AppIdentity.shownVersion(info), "(nightly build) " + version)
    }

    /// Runs nightly_label.sh of the iPhone on a copy of the app's Info.plist.
    private func builtForPhone(_ environment: [String: String]) throws -> [String: Any] {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent("lime-nightly-" + UUID().uuidString)
        defer { try? files.removeItem(at: folder) }
        let phone = package.deletingLastPathComponent().appendingPathComponent("LimeIME-iOS")
        for name in ["ci_scripts", "LimeSettings"] {
            try files.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let plist = folder.appendingPathComponent("LimeSettings/Info.plist")
        try files.copyItem(at: phone.appendingPathComponent("LimeSettings/Info.plist"), to: plist)
        let script = folder.appendingPathComponent("ci_scripts/nightly_label.sh")
        try files.copyItem(at: phone.appendingPathComponent("ci_scripts/nightly_label.sh"), to: script)
        let run = Process()
        run.executableURL = URL(fileURLWithPath: "/bin/sh")
        run.arguments = [script.path]
        run.environment = environment
        try run.run()
        run.waitUntilExit()
        XCTAssertEqual(run.terminationStatus, 0)
        let read = try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil)
        return try XCTUnwrap(read as? [String: Any])
    }

    func testPhoneNightlyIsDefaultOnLime7Only() throws {
        let nightly = try builtForPhone(["CI_WORKFLOW": "Default", "CI_BRANCH": "lime7"])
        XCTAssertEqual(nightly["CFBundleShortVersionString"] as? String, "$(MARKETING_VERSION)")
        XCTAssertEqual(nightly["CFBundleVersion"] as? String, "$(CURRENT_PROJECT_VERSION)")
        XCTAssertEqual(AppIdentity.shownVersion(["CFBundleShortVersionString": "7.0.1",
                                                 "LIMENightly": nightly["LIMENightly"] ?? false]),
                       "(nightly build) 7.0.1")
        let testFlight = try builtForPhone(["CI_WORKFLOW": "LIME 7 Internal TestFlight", "CI_BRANCH": "lime7"])
        XCTAssertEqual(testFlight["LIMENightly"] as? Bool, true)
        for other in [["CI_WORKFLOW": "Default", "CI_BRANCH": "master"], ["CI_WORKFLOW": "Default", "CI_TAG": "v7.0.1"],
                      ["CI_WORKFLOW": "Release", "CI_BRANCH": "lime7"],
                      ["CI_WORKFLOW": "LIME 7 Internal TestFlight", "CI_BRANCH": "master"], [:]] {
            XCTAssertNil(try builtForPhone(other)["LIMENightly"], "\(other)")
        }
    }

    func testOtherBuildsShowNoLabel() throws {
        let info = try built([:])
        XCTAssertEqual(AppIdentity.shownVersion(info), info["CFBundleShortVersionString"] as? String)
    }
}

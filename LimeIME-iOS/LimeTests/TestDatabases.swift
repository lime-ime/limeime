import XCTest

/// How long a test waits for work in the background, such as a pick that LIME saves with a low priority. Such a wait ends as soon
/// as the work is done. With four simulators at the same time, as on Xcode Cloud, one pick took more than 5 seconds.
/// Do not use it to check that something does not happen.
let longestWait: TimeInterval = 40

/// The databases of the repository for the tests. Xcode Cloud builds on one machine and tests on another one that has no
/// repository, so a test must not open a file by the path of its source.
enum TestDatabases {
    /// The default database of LIME. The build copies it from the repository into the app.
    static func shipped() throws -> URL {
        try XCTUnwrap(Bundle.main.url(forResource: "lime", withExtension: "db"), "lime.db is not in the app")
    }

    /// A file of the folder Database, for example cj.zip. The build copies each .zip of it into the test bundle.
    static func file(_ name: String) throws -> URL {
        let url = Bundle(for: BundleOfTheTests.self).bundleURL.appendingPathComponent("Database/\(name)")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: url.path])
        }
        return url
    }

    private final class BundleOfTheTests {}
}

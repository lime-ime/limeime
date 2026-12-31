import Foundation
import GRDB

/// The settings of the Mac in a backup. The input method gives these functions, because only it knows its settings.
public enum MacPreferenceBackup {
    public static var write: ((UserDefaults) throws -> Data)?
    public static var read: ((Data, UserDefaults) throws -> Bool)?
}

/// The Mac: one program and one file, the lime.db that the input method types from.
struct MacDatabaseHost: DatabaseHost {
    let databaseDirectory: URL

    init(directory: URL = MacDatabaseHost.standard) {
        databaseDirectory = directory
    }

    /// The folder of main.swift. A test process gets a folder of its own, so that no test can reach the data of the user.
    static let standard: URL = {
        let files = FileManager.default
        guard NSClassFromString("XCTestCase") == nil,
              let support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return files.temporaryDirectory.appendingPathComponent("LIME-tests-" + UUID().uuidString)
        }
        return support.appendingPathComponent("LIME")
    }()

    var isKeyboard: Bool { false }
    var keepsKeyboardCopy: Bool { false }

    /// In the input method, its own name gives no suite, and LIMEPreferenceManager then uses the standard preferences, where the Mac keeps its settings.
    var preferenceSuite: String {
        NSClassFromString("XCTestCase") == nil ? "org.limeime.inputmethod.LIME" : "org.limeime.tests.data"
    }

    /// A test process has no app bundle. It gets the file that the other tests of the Mac use.
    var suppliedDatabase: URL? {
        if NSClassFromString("XCTestCase") != nil, let path = ProcessInfo.processInfo.environment["LIME_DATABASE"] {
            return URL(fileURLWithPath: path)
        }
        return Bundle.main.url(forResource: "lime", withExtension: "db")
    }

    func preferenceManifest(from defaults: UserDefaults) throws -> Data {
        // Without the input method there are no settings, and the backup says so truly.
        try MacPreferenceBackup.write?(defaults) ?? JSONSerialization.data(withJSONObject:
            ["schema": 1, "sourcePlatform": "macos", "preferences": [String: Any]()], options: [.sortedKeys])
    }

    func restorePreferenceManifest(_ data: Data, into defaults: UserDefaults) throws -> Bool {
        try MacPreferenceBackup.read?(data, defaults) ?? false
    }

    /// The input method keeps lime.db open in WAL mode, so the newest words are not in the file yet. VACUUM INTO
    /// reads them too.
    func backupSource(of live: URL) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LIME-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let copy = folder.appendingPathComponent(live.lastPathComponent)
        do {
            try DatabaseQueue(path: live.path).writeWithoutTransaction { database in
                try database.execute(sql: "VACUUM INTO ?", arguments: [copy.path])
            }
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        return copy
    }

    func runInBackground(_ reason: String, _ work: @escaping (Bool) -> Void) {
        DispatchQueue.global(qos: .utility).async { work(false) }
    }
}

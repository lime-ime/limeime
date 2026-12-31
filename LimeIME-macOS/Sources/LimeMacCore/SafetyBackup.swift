import Foundation

/// The backup that LIME makes before 還原 and 還原預設資料庫, in the folder "backups" beside lime.db. It is a package of
/// lime-core, so 還原 reads it.
public enum SafetyBackup {
    public static let kept = 3
    private static let prefix = "lime_safety_"

    public static func folder(of live: URL) -> URL {
        live.deletingLastPathComponent().appendingPathComponent("backups", isDirectory: true)
    }

    /// The number in the name. It only grows, so the order does not follow the clock.
    private static func number(_ name: String) -> Int {
        Int(name.dropFirst(prefix.count).prefix { $0 != "_" }) ?? 0
    }

    /// The safety backups, the oldest first.
    public static func list(of live: URL) -> [URL] {
        let folder = folder(of: live)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasPrefix(prefix) && $0.hasSuffix(".zip") }
            .sorted { number($0) < number($1) }.map { folder.appendingPathComponent($0) }
    }

    /// A new one. The older ones stay until `trim`.
    public static func write(of live: URL, settings: URL?, date: Date = Date()) throws -> URL {
        let folder = folder(of: live)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let next = (list(of: live).last.map { number($0.lastPathComponent) } ?? 0) + 1
        let file = folder.appendingPathComponent(prefix + String(format: "%08d_", next) + format.string(from: date) + ".zip")
        try Replacement.write(package: file, of: live, settings: settings)
        return file
    }

    /// The same file with the present content of lime.db. An error leaves the earlier content.
    public static func rewrite(_ file: URL, of live: URL, settings: URL?) throws {
        let next = file.appendingPathExtension("part")
        try? FileManager.default.removeItem(at: next)
        defer { try? FileManager.default.removeItem(at: next) }
        try Replacement.write(package: next, of: live, settings: settings)
        _ = try FileManager.default.replaceItemAt(file, withItemAt: next)
    }

    /// Keep the newest `kept`.
    public static func trim(of live: URL) {
        for file in list(of: live).dropLast(kept) { try? FileManager.default.removeItem(at: file) }
    }
}

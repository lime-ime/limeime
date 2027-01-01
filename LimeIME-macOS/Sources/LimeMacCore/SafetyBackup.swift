import Foundation

/// The writing of a safety copy on the Mac. The names and the count are in SafetyCopies.swift, as on the iPhone.
extension SafetyBackup {
    /// A new one. The older ones stay until `trim`.
    public static func write(of live: URL, settings: URL?, date: Date = Date()) throws -> URL {
        let file = try next(of: live, date: date)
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
}

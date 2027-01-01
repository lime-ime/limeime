import Foundation

/// The safety copies of lime.db, in the folder "backups" beside it. Each one is a backup package of lime-core, so
/// 還原 reads it. The iPhone and the Mac name, count and trim them here.
public enum SafetyBackup {
    public static let kept = 3
    private static let prefix = "lime_safety_"
    private static let dateFormat = "yyyyMMdd-HHmmss-SSS"

    public static func folder(of live: URL) -> URL {
        live.deletingLastPathComponent().appendingPathComponent("backups", isDirectory: true)
    }

    /// The number in the name. It only grows, so the order does not follow the clock.
    private static func number(_ name: String) -> Int {
        Int(name.dropFirst(prefix.count).prefix { $0 != "_" }) ?? 0
    }

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return formatter
    }

    /// The safety copies, the oldest first.
    public static func list(of live: URL) -> [URL] {
        let folder = folder(of: live)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasPrefix(prefix) && $0.hasSuffix(".zip") }
            .sorted { number($0) < number($1) }.map { folder.appendingPathComponent($0) }
    }

    /// The name of the next copy. The folder is there afterwards.
    public static func next(of live: URL, date: Date = Date()) throws -> URL {
        let folder = folder(of: live)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let next = (list(of: live).last.map { number($0.lastPathComponent) } ?? 0) + 1
        return folder.appendingPathComponent(
            prefix + String(format: "%08d_", next) + formatter(dateFormat).string(from: date) + ".zip")
    }

    /// Keep the newest `kept`.
    public static func trim(of live: URL) {
        for file in list(of: live).dropLast(kept) { try? FileManager.default.removeItem(at: file) }
    }

    /// The text for the user after a damaged lime.db. `copy` is nil if the supplied database is in use.
    public static func recoveryNotice(copy: URL?) -> String {
        let end = "毀損的檔案保留在原資料夾。"
        guard let copy else {
            return "資料庫毀損，而且沒有可用的安全備份，萊姆已改用內建的預設資料庫。" + end
        }
        let stamp = copy.deletingPathExtension().lastPathComponent.split(separator: "_").last.map(String.init) ?? ""
        let date = formatter(dateFormat).date(from: stamp).map(formatter("yyyy/MM/dd HH:mm").string) ?? stamp
        return "資料庫毀損，萊姆已改用 \(date) 的安全備份。" + end
    }
}

import Foundation
import LimeMacCore

/// The settings of a backup, on the disk from before the swap of its data until they are applied. If the process ends
/// between the two, the next start applies them.
enum PendingSettings {
    /// Where `DatabasePage` finds what a start could not restore.
    static let noticeKey = "restore_notice"

    static func file(of live: URL) -> URL { live.appendingPathExtension("settings") }

    /// At a start, before the leftovers of a replacement go: the settings to apply, or nil. With a staged file, the swap
    /// has not happened, and the settings go.
    static func take(_ live: URL) -> Data? {
        let pending = file(of: live)
        defer { try? FileManager.default.removeItem(at: pending) }
        guard !FileManager.default.fileExists(atPath: Replacement.staged(live).path) else { return nil }
        return try? Data(contentsOf: pending)
    }

    static func apply(_ data: Data) {
        if (try? SettingsBackup.restore(data, into: .standard)) != true {
            UserDefaults.standard.set(SettingsNotRestored().localizedDescription, forKey: noticeKey)
        }
    }
}

struct SettingsNotRestored: LocalizedError {
    var errorDescription: String? { "資料庫已還原，但備份中的喜好設定沒有完整還原。" }
}

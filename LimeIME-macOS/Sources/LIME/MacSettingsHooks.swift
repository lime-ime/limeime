import AppKit
import Carbon
import LimeIME
import LimeMacCore
import SwiftUI

/// Whether LIME is an input source of the user, and whether it is the current one.
struct InputSource: Equatable {
    var isAdded = false
    var isCurrent = false

    static let identifier = "org.limeime.inputmethod.LIME"
    static var current: () -> InputSource = {
        var result = InputSource()
        result.isAdded = source() != nil
        if let now = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
           let pointer = TISGetInputSourceProperty(now, kTISPropertyInputSourceID) {
            result.isCurrent = Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String == identifier
        }
        return result
    }

    /// The enabled source. `false`: not those that are only installed.
    private static func source() -> TISInputSource? {
        let wanted = [kTISPropertyInputSourceID as String: identifier] as CFDictionary
        let list = TISCreateInputSourceList(wanted, false)?.takeRetainedValue() as? [TISInputSource]
        return list?.first
    }

    static func select() {
        if let source = source() { TISSelectInputSource(source) }
    }

    static func openKeyboardSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// What the settings views of the iPad get from the input method.
enum MacSettingsHooks {
    static func install() {
        MacSettings.database = { LimeInputController.database }
        MacSettings.supplied = { LimeInputController.seed }
        MacSettings.clone = { try Replacement.clone($0, to: $1) }
        MacSettings.change = { LimeInputController.changeDatabase(write: $0, completion: $1) }
        MacSettings.message = message
        MacSettings.available = { Preferences.availableMethods.map(\.rawValue) }
        MacSettings.activate = { SettingsWindow.activate() }
        MacSettings.preferences = { AnyView(SettingsForm()) }
        MacSettings.methodOptions = { table in
            AnyView(InputMethod(rawValue: table).map { SettingsForm(fixed: $0) })
        }
        MacSettings.inputSource = {
            let now = InputSource.current()
            return (now.isAdded, now.isCurrent)
        }
        MacSettings.selectInputSource = InputSource.select
        MacSettings.openKeyboardSettings = InputSource.openKeyboardSettings
        MacSettings.showLicense = {
            if let file = Bundle.main.url(forResource: "版權說明", withExtension: "md") { LicensePage.show(file) }
        }
        MacSettings.backup = { DatabaseActions.backup(to: $0, completion: $1) }
        MacSettings.restoreIsMerge = { file in
            do { return try MacDatabasePackage.kind(of: file) == .merge }
            catch { throw DatabaseActions.forUser(error) }
        }
        MacSettings.restore = { file, done in
            do {
                DatabaseActions.restore(file, kind: try MacDatabasePackage.kind(of: file)) {
                    done(status($0, "資料庫還原完成"))
                }
            } catch { done(status(DatabaseActions.forUser(error), "")) }
        }
        MacSettings.restoreDefault = { done in DatabaseActions.restoreDefault { done(status($0, "已還原預設資料庫")) } }
        MacSettings.safetyBackups = SafetyBackup.kept
        MacSettings.showSafetyBackups = {
            guard let live = LimeInputController.database else { return }
            let folder = SafetyBackup.folder(of: live)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
            NSWorkspace.shared.open(folder)
        }
        MacSettings.pendingNotice = {
            let notice = UserDefaults.standard.string(forKey: PendingSettings.noticeKey)
            UserDefaults.standard.removeObject(forKey: PendingSettings.noticeKey)
            return notice
        }
    }

    static func message(_ error: Error) -> String {
        if let failure = error as? LimeInputController.ChangeFailure {
            return failure == .busy ? "資料庫使用中，請再試一次。" : "資料庫尚未就緒。"
        }
        if error as? Replacement.Failure == .notUndone { return "新的資料庫已在使用中，但無法確認已寫入磁碟。" }
        return error.localizedDescription
    }

    /// With the settings missing, the data is restored.
    private static func status(_ error: Error?, _ success: String) -> String {
        error.map { $0 is SettingsNotRestored ? $0.localizedDescription : "還原失敗：\($0.localizedDescription)" } ?? success
    }
}

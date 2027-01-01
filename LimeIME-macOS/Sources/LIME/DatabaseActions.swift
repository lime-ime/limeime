import Foundation
import LimeIME
import LimeMacCore

/// What a step of a backup or a restore works on.
enum Part { case file, safety, present, seed, output }

/// An error that is not one of the chosen file: it names what failed.
struct DatabaseFailure: LocalizedError {
    let part: Part
    let reason: Error

    /// The errors of the chosen file have texts of their own, and so does a busy database.
    init?(of part: Part, _ reason: Error) {
        if part == .file { return nil }
        if case LimeInputController.ChangeFailure.busy = reason { return nil }
        self.part = part
        self.reason = reason
    }

    var errorDescription: String? {
        switch part {
        case .safety: return "無法建立安全備份（\(cause)），沒有進行還原。原有資料沒有變更。"
        case .seed: return "無法使用內建的預設資料庫（\(cause)）。原有資料沒有變更。"
        case .output: return "無法寫入備份檔（\(cause)）。"
        case .present, .file: return "無法處理目前的資料庫（\(cause)）。原有資料沒有變更。"
        }
    }

    private var cause: String {
        switch reason {
        case Replacement.Failure.core(let code, _):
            let texts: [Int32: String] = [2: "找不到資料庫", 3: "無法讀寫檔案", 4: "儲存空間不足", 6: "資料庫毀損",
                                          7: "資料庫來自較新版本", 11: "資料庫使用中"]
            return texts[code] ?? "錯誤代碼 \(code)"
        case Replacement.Failure.unusable: return "資料庫無法使用"
        case CocoaError.fileWriteOutOfSpace, POSIXError.ENOSPC: return "儲存空間不足"
        case let error as LocalizedError: return error.localizedDescription
        default:
            let error = reason as NSError
            return "無法讀寫檔案，錯誤代碼 \(error.code)"
        }
    }
}

/// lime.db does not open after a failed restore.
struct SafetyBackupKept: LocalizedError {
    let file: URL

    var errorDescription: String? {
        "目前的資料庫無法開啟。原有資料的安全備份保留在「\(file.path)」，可以用「還原資料庫」取回。"
    }
}

/// The new file is in use, but it may not be on the disk, and the old one could not take its place again.
struct NewDataKeptOld: LocalizedError {
    let file: URL

    var errorDescription: String? {
        "新的資料庫已在使用中，但無法確認已寫入磁碟。原有資料的安全備份保留在「\(file.path)」，可以用「還原資料庫」取回。"
    }
}

/// What the 資料庫 page does. Call on the main thread. `completion` runs on the main thread, in a later turn of it.
enum DatabaseActions {
    static var queue = DispatchQueue.global(qos: .userInitiated)

    /// 備份: the package of lime-core with the settings. Supplied tables are in it. It is not encrypted.
    static func backup(to output: URL, completion: @escaping (Error?) -> Void) {
        func done(_ error: Error?) { DispatchQueue.main.async { completion(error.map(forUser)) } }
        func failed(_ error: Error) { done(DatabaseFailure(of: .present, error) ?? error) }
        guard !LimeInputController.changingDatabase else { return done(LimeInputController.ChangeFailure.busy) }
        guard let live = LimeInputController.database else { return done(LimeInputController.ChangeFailure.noDatabase) }
        let manifest: Data
        do { manifest = try SettingsBackup.manifest(from: .standard) }
        catch { return failed(error) }
        // The keyboard that the settings of the backup name. A phone reads its row from lime.db.
        let type = (((try? JSONSerialization.jsonObject(with: manifest)) as? [String: Any])?["preferences"]
            as? [String: Any])?["phonetic_keyboard_type"] as? String ?? "standard"
        queue.async {
            let manager = FileManager.default
            do {
                // Not beside the output: the panel gives access to the chosen file only (#447). The folder of macOS is
                // on the volume of the output, so that the name appears only for a complete file.
                let staging: URL
                do {
                    staging = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                              appropriateFor: output, create: true)
                } catch { return done(DatabaseFailure(of: .output, error)!) }
                defer { try? manager.removeItem(at: staging) }
                let part = staging.appendingPathComponent("backup.zip")
                // The words that wait for lime.db belong to the backup.
                guard LearningQueue.shared.flush() else {
                    return done(DatabaseFailure(of: .present, Replacement.Failure.core(11, sqlite: 0))!)
                }
                let folder = try temporaryFolder()
                defer { try? manager.removeItem(at: folder) }
                let settings = folder.appendingPathComponent("lime_prefs.json")
                try manifest.write(to: settings)
                let source = folder.appendingPathComponent("lime.db")
                try Replacement.snapshot(live, to: source)
                try MacDatabasePackage.fitPhoneLayout(of: source, to: type)
                do {
                    try Replacement.write(package: part, of: source, settings: settings)
                } catch Replacement.Failure.core(let code, let sqlite) where code == 3 || code == 4 {
                    return done(DatabaseFailure(of: .output, Replacement.Failure.core(code, sqlite: sqlite))!)
                }
                guard rename(part.path, output.path) == 0 else {
                    return done(DatabaseFailure(of: .output, POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO))!)
                }
                done(nil)
            } catch { failed(error) }
        }
    }

    /// 還原 of a file of `kind` (MacDatabasePackage.kind), after a safety backup.
    static func restore(_ package: URL, kind: MacDatabasePackage.Kind,
                        step: @escaping (Replacement.Step) throws -> Void = { _ in },
                        completion: @escaping (Error?) -> Void) {
        var restored: Data?
        var settingsMissing = false
        let live = LimeInputController.database
        replace(step: step, base: kind == .merge ? .present : .other, make: { live, folder, blame in
            // A merge brings data only. lime-core has the same rule: "The settings of a package and the table files of
            // DIME have no use in a merge."
            restored = kind == .replace ? try MacDatabasePackage.settings(in: package) : nil
            switch kind {
            case .replace:
                return try MacDatabasePackage.extract(from: package, into: folder)
            case .merge:
                let file = folder.appendingPathComponent("merged.db")
                blame(.present)
                try LearningQueue.shared.snapshot(live) { try Replacement.snapshot(live, to: file) }
                blame(.file)
                try Replacement.merge(package, into: file)
                return file
            }
        }, meanwhile: { safety, staged, blame in
            // The safety backup is the package of the present lime.db: it brings what was changed meanwhile.
            if kind == .merge { try Replacement.merge(safety, into: staged) }
        }, writing: {
            if let restored, let live { try? restored.write(to: PendingSettings.file(of: live), options: .atomic) }
        }, applied: {
            guard let restored else { return }
            if (try? SettingsBackup.restore(restored, into: .standard)) != true { settingsMissing = true }
        }, completion: { error in
            if let live { try? FileManager.default.removeItem(at: PendingSettings.file(of: live)) }
            completion(error ?? (settingsMissing ? SettingsNotRestored() : nil))
        })
    }

    /// 還原預設資料庫: the lime.db of the installation, after a safety backup. The settings stay, as on the iPad.
    static func restoreDefault(completion: @escaping (Error?) -> Void) {
        let seed = LimeInputController.seed
        // A sentence that is still open was typed before the button: it is learned by the present file.
        LimeInputController.commitOpenText()
        replace(base: .other, make: { _, _, blame in
            blame(.seed)
            guard let seed else { throw LimeInputController.ChangeFailure.noDatabase }
            return seed
        }, meanwhile: { _, _, _ in }, applied: {}, completion: completion)
    }

    private static func replace(step: @escaping (Replacement.Step) throws -> Void = { _ in },
                                base: LimeInputController.Base, make: @escaping (_ live: URL, _ folder: URL, _ blame: (Part) -> Void) throws -> URL,
                                meanwhile: @escaping (_ safety: URL, _ staged: URL, _ blame: (Part) -> Void) throws -> Void,
                                writing: @escaping () -> Void = {},
                                applied: @escaping () -> Void, completion: @escaping (Error?) -> Void) {
        func refuse(_ error: Error) { DispatchQueue.main.async { completion(forUser(error)) } }
        let folder: URL, settings: URL
        do {
            folder = try temporaryFolder()
            settings = folder.appendingPathComponent("lime_prefs.json")
            try SettingsBackup.manifest(from: .standard).write(to: settings)
        } catch { return refuse(error) }
        let live = LimeInputController.database
        var safety: URL?
        // What the present step works on, for the text of an error.
        var part = Part.file
        LimeInputController.replaceDatabase(madeFrom: { live in
            part = .safety
            safety = try SafetyBackup.write(of: live, settings: settings)
            part = .file
            return try make(live, folder) { part = $0 }
        }, from: base, meanwhile: { live, staged in
            guard let safety else { return }
            part = .safety
            try SafetyBackup.rewrite(safety, of: live, settings: settings)
            part = .present
            try meanwhile(safety, staged) { part = $0 }
        }, applied: applied, queue: queue, writing: { part = .present; writing() }, step: step, completion: { error in
            try? FileManager.default.removeItem(at: folder)
            // After an error lime.db is as it was, so its new safety backup must not push out an older one. If lime.db
            // does not open now, this backup can be the only good copy, and it stays.
            var only: URL?
            let notUndone = error as? Replacement.Failure == .notUndone
            if notUndone {
                only = safety
            } else if error == nil {
                if let live { SafetyBackup.trim(of: live) }
            } else if let safety, let live {
                if Replacement.opens(live) { try? FileManager.default.removeItem(at: safety) }
                else { only = safety }
            }
            // This can run inside the handling of a key, where no window must open.
            DispatchQueue.main.async {
                completion(error.map { failure -> Error in
                    if let only, notUndone { return NewDataKeptOld(file: only) }
                    if let only { return SafetyBackupKept(file: only) }
                    return DatabaseFailure(of: part, failure) ?? forUser(failure)
                })
            }
        })
    }

    static func forUser(_ error: Error) -> Error {
        switch error {
        case is DatabaseFailure, is SafetyBackupKept, is NewDataKeptOld, is SettingsNotRestored: return error
        case Replacement.Failure.core(let code, _): return MacDatabasePackage.refusal(code)
        // The code of LIME_DAMAGED.
        case Replacement.Failure.unusable: return MacDatabasePackage.refusal(6)
        case LimeInputController.ChangeFailure.busy: return MacDatabasePackage.notStarted(busy: true)
        case LimeInputController.ChangeFailure.noDatabase: return MacDatabasePackage.notStarted(busy: false)
        default: return MacDatabasePackage.text(of: error)
        }
    }

    private static func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LIME-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        return folder
    }
}

/*
 *
 *  *
 *  **    Copyright 2026, The LimeIME Open Source Project
 *  **
 *  **    Project Url: http://github.com/lime-ime/limeime/
 *  **
 *  **    This program is free software: you can redistribute it and/or modify
 *  **    it under the terms of the GNU General Public License as published by
 *  **    the Free Software Foundation, either version 3 of the License, or
 *  **    (at your option) any later version.
 *  *
 *  **    This program is distributed in the hope that it will be useful,
 *  **    but WITHOUT ANY WARRANTY; without even the implied warranty of
 *  **    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 *  **    GNU General Public License for more details.
 *  *
 *  **    You should have received a copy of the GNU General Public License
 *  **    along with this program.  If not, see <http://www.gnu.org/licenses/>.
 *  *
 *
 */

import Foundation
import LimeCoreC

/// The files of lime-core: conversion, merge and backup. The rules are in native/lime-core/include/lime_files.h.
///
/// `database` is always one `lime.db`, with the tables, the language model and the learning inside. Do not call it on the main thread.
/// LimeCore.java is the same for Android.
///
/// Only `FirstStart` and the tests call it. The search is in LimeLd.swift.
enum LimeCore {
    /// The library is the one of its headers. With another one, LIME calls no other function of it.
    static let hasRightVersion: Bool = {
        let version = lime_core_version()
        guard lime_core_check() != 0, version == LIME_CORE_VERSION else {
            NSLog("LimeCore: the library has version %d and the headers %d, so LIME does not use it", version, LIME_CORE_VERSION)
            return false
        }
        return true
    }()

    /// The SQLite of iOS can be too old for lime-core. Then no first start runs, and the present search stays.
    static let hasUsableSQLite = hasRightVersion && lime_sqlite_version(nil).code == LIME_OK

    /// One line of the report, for a file or a table. `part` and `status` are `LIME_PART_...` and `LIME_STATUS_...`.
    struct Line: Equatable {
        let part: Int, status: Int
        let name: String
        let added: UInt64, changed: UInt64, skipped: UInt64
        let detail: String
    }

    struct Result {
        /// `LIME_OK` or an error. `sqlite` is the code of SQLite, or 0.
        let code: Int, sqlite: Int
        let lines: [Line]

        @discardableResult
        func orThrow() throws -> Result {
            guard code == LIME_OK else { throw Failure(result: self) }
            return self
        }
    }

    struct Failure: Error {
        let result: Result
    }

    /// Return false to stop the work. The result is then `LIME_CANCELLED`.
    typealias Progress = (_ phase: Int, _ done: UInt64, _ total: UInt64) -> Bool

    /// Brings the learned words of the tables into `ngram`. A later call also takes what the tables learned after the last one, so call it
    /// after each import of a table. A word that the user removed stays away. A second call changes nothing. `LIME_STATUS_PARTIAL` is
    /// no error: some words of the tables stay out.
    static func updateLearning(database: URL, progress: Progress? = nil) -> Result {
        call([database], progress) { lime_learning_update($0[0], onProgress, onLine, $1) }
    }

    /// Adds or replaces the supplied rows of the language model. It does not read or change `related`. It never changes what the user learned, added or removed. It works on the
    /// live database in many short transactions, and the next call goes on after a stop.
    /// - Parameter supplied: the `lime.db` that comes with LIME
    static func renewModel(database: URL, supplied: URL, progress: Progress? = nil) -> Result {
        call([database, supplied], progress) { lime_model_renew_with($0[0], $0[1], UInt32(LIME_RENEW_WITHOUT_RELATED), onProgress, onLine, $1) }
    }

    /// Merges a backup of DIME, or the package of another device with LIME, into a private copy. The larger count is right. `folder` exists,
    /// and lime-core makes its own folder in it. A backup of LIME 6 gives `LIME_SAME_PRODUCT`, because it needs the full restore.
    static func merge(database: URL, backup: URL, folder: URL, progress: Progress? = nil) -> Result {
        call([database, backup, folder], progress) { lime_merge_files($0[0], $0[1], $0[2], onProgress, onLine, $1) }
    }

    /// Writes a backup. `output` must not exist.
    static func writePackage(database: URL, settings: URL?, output: URL, progress: Progress? = nil) -> Result {
        call([database, settings, output], progress) { lime_package_write($0[0], $0[1], $0[2], onProgress, onLine, $1) }
    }

    // MARK: Border to C

    private final class Host {
        let progress: Progress?
        var lines: [Line] = []
        init(_ progress: Progress?) { self.progress = progress }
    }

    private static func call(_ files: [URL?], _ progress: Progress?,
                             _ work: ([LimeUtf8], UnsafeMutableRawPointer) -> LimeResult) -> Result {
        let host = Host(progress)
        // A file that is not given has the size 0.
        let paths = files.map { Array(($0?.path ?? "").utf8CString) }
        let result = Array(paths.joined()).withUnsafeBufferPointer { buffer -> LimeResult in
            var start = 0
            let texts = paths.map { path -> LimeUtf8 in
                defer { start += path.count }
                return LimeUtf8(data: buffer.baseAddress! + start, size: path.count - 1)
            }
            return withExtendedLifetime(host) { work(texts, Unmanaged.passUnretained(host).toOpaque()) }
        }
        return Result(code: Int(result.code), sqlite: Int(result.sqlite), lines: host.lines)
    }

    private static let onProgress: LimeProgress = { context, phase, done, total in
        let host = Unmanaged<Host>.fromOpaque(context!).takeUnretainedValue()
        return host.progress?(Int(phase), done, total) ?? true ? 0 : 1
    }

    private static let onLine: LimeReport = { context, part, status, name, added, changed, skipped, detail in
        func text(_ utf8: LimeUtf8) -> String {
            guard let data = utf8.data else { return "" }
            return String(decoding: UnsafeRawBufferPointer(start: data, count: utf8.size), as: UTF8.self)
        }
        Unmanaged<Host>.fromOpaque(context!).takeUnretainedValue().lines.append(
            Line(part: Int(part), status: Int(status), name: text(name), added: added, changed: changed, skipped: skipped, detail: text(detail)))
    }
}

/// The scores of characters for an import without them, see `lime_scores_open`. The same on Android.
final class LimeScores {
    private var handle: OpaquePointer?

    /// Nil after an error. It reads the whole model one time, so not on the main thread.
    init?(database: URL) {
        let result = LimeLd.withText(database.path) { lime_scores_open($0, &handle) }
        guard result.code == LIME_OK else {
            NSLog("LimeScores: error \(result.code), SQLite \(result.sqlite)")
            return nil
        }
    }

    deinit { lime_scores_close(handle) }

    /// - Parameter character: exactly one. An unknown one has 0.
    func score(_ character: String) -> Int {
        var score: Int32 = 0
        _ = LimeLd.withText(character) { lime_scores_get(handle, $0, &score) }
        return Int(score)
    }
}

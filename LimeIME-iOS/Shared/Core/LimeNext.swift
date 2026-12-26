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

/// The words that can follow a committed text, from the language model and the learned rows of lime.db. The rules are in
/// native/lime-core/include/lime_next.h. LimeNext.java is the same for Android.
///
/// It writes nothing. `close` it before the file is replaced. After that, `words` gives nil.
final class LimeNext {
    /// The kinds of a `Word`, as a sum
    static let learned = Int(LIME_NEXT_LEARNED), own = Int(LIME_NEXT_OWN)
    static let completion = Int(LIME_NEXT_COMPLETION), following = Int(LIME_NEXT_FOLLOWING)
    /// The user used or added it.
    static let ofUser = Int(LIME_NEXT_LEARNED) | Int(LIME_NEXT_OWN)

    /// One result. It continues the last `before` characters of the text.
    struct Word: Equatable {
        let text: String, before: Int, kind: Int
    }

    private let lock = NSLock()
    private var handle: OpaquePointer?

    init(database: URL) throws {
        let result = LimeLd.withText(database.path) { lime_next_open($0, &handle) }
        guard result.code == LIME_OK else { throw LimeLd.Failure(result) }
    }

    deinit { lime_next_close(handle) }

    /// Not on the main thread.
    /// - Parameters:
    ///   - text: the text before the cursor, before a 繁簡 conversion. Only the last 8 Chinese characters have an effect. After a commit
    ///     without a Chinese character at its end, for example 3C, only the pairs of the user come.
    ///   - last: the number of characters of the last commit
    ///   - limit: 1 to 1,000
    func words(after text: String, last: Int, limit: Int) throws -> [Word]? {
        lock.lock()
        defer { lock.unlock() }
        guard let handle else { return nil }
        let list = List(), context = Unmanaged.passUnretained(list).toOpaque()
        let result = LimeLd.withText(text) {
            lime_next_words(handle, $0, Int32(clamping: last), nil, 0, Int32(clamping: limit), Self.onVisit, context)
        }
        withExtendedLifetime(list) {}
        guard result.code == LIME_OK else { throw LimeLd.Failure(result) }
        return list.words
    }

    func close() {
        lock.withLock {
            lime_next_close(handle)
            handle = nil
        }
    }

    private final class List {
        var words: [Word] = []
    }

    private static let onVisit: LimeNextVisit = { context, words, count in
        Unmanaged<List>.fromOpaque(context!).takeUnretainedValue().words = UnsafeBufferPointer(start: words, count: count).map {
            Word(text: String(decoding: UnsafeRawBufferPointer(start: $0.text.data, count: $0.text.size), as: UTF8.self),
                 before: Int($0.before), kind: Int($0.kind))
        }
    }
}

/// The pairs of the user in lime.db: a text and the text that follows it. The rules are in native/lime-core/include/lime_pairs.h. `LimeLearn`
/// counts the uses, and `LimeNext` reads the pairs itself. The app and the keyboard change them in their own file, and the exchange brings the
/// decisions to the other one. Not on the main thread, and not in a transaction of LIME. LimePairs.java is the same for Android.
enum LimePairs {
    struct Pair: Equatable {
        let first: String, second: String
        let uses: Int, isRemoved: Bool
    }

    /// All pairs that the user used, added or deleted, in the order of their texts
    static func list(in database: URL) throws -> [Pair] {
        let list = List()
        let result = LimeLd.withText(database.path) { lime_pair_list($0, onVisit, Unmanaged.passUnretained(list).toOpaque()) }
        withExtendedLifetime(list) {}
        guard result.code == LIME_OK else { throw LimeLd.Failure(result) }
        return list.pairs
    }

    /// Also for a pair of the language model. It stays away until `allow`. A later use does not bring it back.
    static func remove(_ first: String, _ second: String, byKeyboard: Bool = false, in database: URL) throws {
        try call(first, second, database) { lime_pair_remove($0, $1, $2, Int32(byKeyboard ? LIME_PAIR_KEYBOARD : LIME_PAIR_APP), -1) }
    }

    /// Takes back `remove`. `LIME_ARGUMENT`: `first` is neither 1 to 8 Chinese characters nor a commit without a Chinese one at its end (3C), or
    /// `second` has not 1 to 64 characters.
    /// - Parameter isNew: the user adds the pair, so it is in the next words without a use too
    static func allow(_ first: String, _ second: String, isNew: Bool, in database: URL) throws {
        try call(first, second, database) { lime_pair_allow($0, $1, $2, Int32(LIME_PAIR_APP | (isNew ? LIME_PAIR_ADDED : 0)), -1) }
    }

    /// Forgets all pairs that the user used or added. This is no deletion: LIME can learn each of them again, and a pair that the user
    /// deleted before stays away. Only for the file of the app. The keyboard follows with the next exchange.
    static func clear(in database: URL) throws {
        let result = LimeLd.withText(database.path) { lime_pair_clear($0, Int32(LIME_PAIR_APP), -1) }
        guard result.code == LIME_OK else { throw LimeLd.Failure(result) }
    }

    private static func call(_ first: String, _ second: String, _ database: URL,
                             _ work: (LimeUtf8, LimeUtf8, LimeUtf8) -> LimeResult) throws {
        let result = LimeLd.withText(database.path) { file in
            LimeLd.withText(first) { first in LimeLd.withText(second) { work(file, first, $0) } }
        }
        guard result.code == LIME_OK else { throw LimeLd.Failure(result) }
    }

    private final class List {
        var pairs: [Pair] = []
    }

    private static let onVisit: LimePairVisit = { context, pairs, count in
        func text(_ utf8: LimeUtf8) -> String { String(decoding: UnsafeRawBufferPointer(start: utf8.data, count: utf8.size), as: UTF8.self) }
        Unmanaged<List>.fromOpaque(context!).takeUnretainedValue().pairs = UnsafeBufferPointer(start: pairs, count: count).map {
            Pair(first: text($0.first), second: text($0.second), uses: Int($0.uses), isRemoved: $0.state == LIME_PAIR_REMOVED)
        }
    }
}

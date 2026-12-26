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
import GRDB

/// What LIME does itself for the next words of lime-core: the text before the cursor, and the list of the supplied pairs. The pairs of the user
/// are in `ngram` and `pair_decision`, and only lime-core reads and writes them. NextWords.java is the same for Android. See LIME7.md.
enum NextWords {
    /// A commit of LIME: the word, and what the application got after a 繁簡 conversion
    struct Commit {
        let word: String, shown: String
    }

    /// The original text before the cursor. The field can have a text that LIME converted, or no text at all.
    /// - Parameters:
    ///   - field: the text before the cursor, or nil
    ///   - commits: the last commits, the newest one last. Never empty.
    ///   - isConverted: the 繁簡 conversion is on. Then only the commits of LIME are the original text.
    static func textBefore(_ field: String?, _ commits: [Commit], isConverted: Bool) -> String {
        guard let last = commits.last else { return "" }
        var rest = Substring(field ?? "")
        // Some fields change the text, or tell it too late.
        guard rest.hasSuffix(last.shown) else { return last.word }
        guard isConverted else { return String(rest.suffix(20)) }
        var text = ""
        for commit in commits.reversed() {
            guard !rest.isEmpty, rest.hasSuffix(commit.shown) else { break }
            text = commit.word + text
            rest = rest.dropLast(commit.shown.count)
        }
        return text
    }

    /// The last `count` characters
    static func end(_ text: String, _ count: Int) -> String {
        var end = String.UnicodeScalarView()
        end.append(contentsOf: text.unicodeScalars.suffix(count))
        return String(end)
    }

    /// All pairs that LIME supplied since 2015, with their numbers. The first start removes them from `related`, see `FirstStart`. Only a hash of each line stays in the memory, 1.3 MB.
    enum Supplied {
        private static let start: UInt64 = 0xcbf2_9ce4_8422_2325, step: UInt64 = 0x100_0000_01b3

        /// The first use reads the file. Only the app has it, and the keyboard reads it there, as the model.
        private static let lines: [UInt64] = {
            do {
                guard let url = SuppliedDatabase.appBundle.url(forResource: "related_released", withExtension: "bin") else { throw CocoaError(.fileNoSuchFile) }
                return try read(LimeDB.unzippedRelatedReleased(url))
            } catch {
                NSLog("NextWords: no list of the supplied pairs. All pairs count as those of the user: %@", "\(error)")
                return []
            }
        }()

        static func has(_ first: String, _ second: String, _ number: Int) -> Bool {
            let hash = "\(first)\t\(second)\t\(number)".utf8.reduce(start) { ($0 ^ UInt64($1)) &* step }
            var low = 0, high = lines.count
            while low < high {
                let middle = (low + high) / 2
                if lines[middle] < hash { low = middle + 1 } else { high = middle }
            }
            return low < lines.count && lines[low] == hash
        }

        private static func read(_ data: Data) -> [UInt64] {
            var found: [UInt64] = []
            found.reserveCapacity(160_000)
            var hash = start
            data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                for byte in bytes {
                    if byte == UInt8(ascii: "\n") {
                        found.append(hash)
                        hash = start
                    } else {
                        hash = (hash ^ UInt64(byte)) &* step
                    }
                }
            }
            if hash != start { found.append(hash) }
            return found.sorted()
        }
    }
}

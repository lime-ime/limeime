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

import CoreText
import Foundation
import LimeCoreC

/// The emoji of lime-core. The rules are in native/lime-core/include/lime_emoji.h. LimeEmoji.java is the same for Android.
///
/// One session for the whole process. It is never closed, so all threads can call all functions at the same time. After an error, a list
/// is empty. The counts of the user stay in the table emoji_user: `LimeDB` gives them with `setUsed`.
final class LimeEmoji {
    /// Nil if it does not work. The first use reads the whole file and asks the system about each emoji. The keyboard does it in a background
    /// thread when it starts, and all others wait for its end. So no list ever has an emoji that the system cannot show. Only the keyboard has
    /// the file, because the app shows no emoji.
    static let shared: LimeEmoji? = {
        guard LimeCore.hasRightVersion, let file = Bundle(for: LimeEmoji.self).url(forResource: "emoji", withExtension: "bin"),
              let data = try? NSData(contentsOf: file, options: .mappedIfSafe), let emoji = LimeEmoji(data) else {
            NSLog("LimeEmoji: no emoji.bin, or lime-core refuses it")
            return nil
        }
        emoji.showOnly(canShow)
        return emoji
    }()

    /// Every system can show it. If the question below says no, then the question is wrong and not the system.
    private static let knownToAll = "😀"
    private static let font = CTFontCreateWithName("AppleColorEmoji" as CFString, 20, nil)
    private static let width = line(knownToAll).width

    /// Smileys, people, animals, food, travel, activities, objects, symbols, flags
    static let groups = 0..<9
    /// The time of a search grows with its text, and a user can paste a long one.
    private static let longestText = 100

    /// lime-core reads these bytes until the end.
    private let data: NSData
    private let session: OpaquePointer

    init?(_ data: NSData) {
        var session: OpaquePointer?
        guard lime_emoji_open(data.bytes.assumingMemoryBound(to: UInt8.self), data.length, &session).code == LIME_OK,
              let session else { return nil }
        self.data = data
        self.session = session
    }

    deinit { lime_emoji_close(session) }

    /// True if the system has one picture for it, and not an empty box or several pictures beside each other
    static func canShow(_ emoji: String) -> Bool {
        // Some pictures have several parts at the same place, so the number of glyphs says nothing.
        let line = line(emoji)
        return line.isOfFont && abs(line.width - width) < width / 10
    }

    private static func line(_ text: String) -> (width: Double, isOfFont: Bool) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.init(kCTFontAttributeName as String): font]))
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        let isOfFont = !runs.isEmpty && runs.allSatisfy { run in
            guard let used = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] else { return false }
            var glyphs = [CGGlyph](repeating: 0, count: CTRunGetGlyphCount(run))
            CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
            return (CTFontCopyPostScriptName(used as! CTFont) as String).contains("ColorEmoji") && !glyphs.contains(0)
        }
        return (CTLineGetTypographicBounds(line, nil, nil, nil), isOfFont)
    }

    /// All lists leave out the others. A new call replaces the answers of the last one.
    func showOnly(_ canShow: (String) -> Bool) {
        let isAnswer = canShow(Self.knownToAll)
        if !isAnswer { NSLog("LimeEmoji: the system gives no answer about its emoji, so LIME shows all") }
        let code = withoutActuallyEscaping(canShow) { canShow in
            let question = Question(canShow: canShow)
            return withExtendedLifetime(question) {
                lime_emoji_filter(session, isAnswer ? Self.onQuestion : nil, Unmanaged.passUnretained(question).toOpaque())
            }.code
        }
        if code != LIME_OK { NSLog("LimeEmoji: the filter gives the error \(code)") }
    }

    /// For the candidates of a word or of the typed letters
    func candidates(_ text: String, limit: Int) -> [String] { search(LIME_EMOJI_CANDIDATE, text, limit) }

    /// For the search field of the panel
    func panel(_ text: String, limit: Int) -> [String] { search(LIME_EMOJI_PANEL, text, limit) }

    /// The emoji of `setUsed`, the last use first
    func recent(limit: Int) -> [String] { list { lime_emoji_recent(session, max(limit, 0), Self.onVisit, $0) } }

    /// All emoji of one of the `groups`
    func group(_ group: Int) -> [String] { list { lime_emoji_group(session, Int32(clamping: group), Self.onVisit, $0) } }

    /// The recent emoji change the order of the other lists too. The new ones replace the old ones.
    func setUsed(_ used: [(emoji: String, lastUsed: Int64)]) {
        let texts = used.map { Array($0.emoji.utf8CString) }
        Array(texts.joined()).withUnsafeBufferPointer { buffer in
            var start = 0
            let uses = zip(texts, used).map { text, use -> LimeEmojiUse in
                defer { start += text.count }
                return LimeEmojiUse(emoji: LimeUtf8(data: buffer.baseAddress! + start, size: text.count - 1), last_used: use.lastUsed)
            }
            let code = lime_emoji_set_used(session, uses, uses.count).code
            if code != LIME_OK { NSLog("LimeEmoji: the recent emoji give the error \(code)") }
        }
    }

    // MARK: Border to C

    private func search(_ mode: Int, _ text: String, _ limit: Int) -> [String] {
        LimeLd.withText(String(text.prefix(Self.longestText))) { text in
            list { lime_emoji_search(session, Int32(mode), text, max(limit, 0), Self.onVisit, $0) }
        }
    }

    private final class Question {
        let canShow: (String) -> Bool
        init(canShow: @escaping (String) -> Bool) { self.canShow = canShow }
    }

    private static let onQuestion: LimeEmojiCanShow = { context, row in
        Unmanaged<Question>.fromOpaque(context!).takeUnretainedValue().canShow(LimeEmoji.text(row!.pointee)) ? 1 : 0
    }

    private static func text(_ row: LimeEmojiRow) -> String {
        String(decoding: UnsafeRawBufferPointer(start: row.emoji.data, count: row.emoji.size), as: UTF8.self)
    }

    private final class Found {
        var emoji: [String] = []
    }

    private func list(_ work: (UnsafeMutableRawPointer) -> LimeResult) -> [String] {
        let found = Found()
        let code = withExtendedLifetime(found) { work(Unmanaged.passUnretained(found).toOpaque()) }.code
        if code != LIME_OK { NSLog("LimeEmoji: error \(code)") }
        return found.emoji
    }

    private static let onVisit: LimeEmojiVisit = { context, rows, count in
        Unmanaged<Found>.fromOpaque(context!).takeUnretainedValue().emoji = UnsafeBufferPointer(start: rows, count: count).map(LimeEmoji.text)
    }
}

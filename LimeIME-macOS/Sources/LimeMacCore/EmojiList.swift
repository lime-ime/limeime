import CoreText
import Foundation
import LimeCoreC

/// The emoji of 候選字包含表情符號. lime-core searches `emoji.bin`, as on the phones, or without it the rows of the table
/// `emoji_data` of lime.db.
public enum EmojiList {
    /// The installed lime.db. A personal one of an earlier version can have no emoji rows.
    public static var installed: URL?
    /// `emoji.bin` of the installation, and its bytes, which the sessions read.
    public static var data: URL?
    private static var bytes: NSData?
    /// One session for each database. lime-core forbids its open on the thread of the user interface.
    private static let queue = DispatchQueue(label: "org.limeime.LIME.emoji", qos: .userInitiated)
    private static var sessions: [String: OpaquePointer] = [:]
    /// After a failed open, the time of the next try. DIME 2 waits 60 s too (Emoji.cpp).
    private static var retry: [String: Date] = [:]

    /// The next list reads the rows again. For a replaced lime.db.
    public static func forget() {
        queue.sync {
            sessions.values.forEach { _ = lime_emoji_close($0) }
            sessions = [:]
            retry = [:]
        }
    }

    /// Read the rows before the first list needs them.
    public static func prepare(_ database: URL) {
        queue.async { _ = session(database) }
    }

    /// At most 8 emoji of a word, in the order of lime-core. It waits for a read that is not complete.
    static func find(_ word: String, database: URL) -> [String] {
        queue.sync {
            guard let session = session(database) else { return [] }
            var found: [String] = []
            let visit: LimeEmojiVisit = { context, rows, count in
                context!.assumingMemoryBound(to: [String].self).pointee =
                    UnsafeBufferPointer(start: rows, count: count).map {
                        String(decoding: UnsafeRawBufferPointer(start: $0.emoji.data, count: $0.emoji.size), as: UTF8.self)
                    }
            }
            let result = word.withUTF8View { text in
                withUnsafeMutablePointer(to: &found) {
                    lime_emoji_search(session, Int32(LIME_EMOJI_CANDIDATE), text, 8, visit, $0)
                }
            }
            return result.code == LIME_OK ? found : []
        }
    }

    /// macOS draws a character that no font has with the font LastResort.
    private static func canDraw(_ emoji: LimeUtf8) -> Int32 {
        let text = String(decoding: UnsafeRawBufferPointer(start: emoji.data, count: emoji.size), as: UTF8.self)
        let font = CTFontCreateWithName("AppleColorEmoji" as CFString, 16, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text,
            attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
        let drawn = (CTLineGetGlyphRuns(line) as! [CTRun]).allSatisfy { run in
            let attributes = CTRunGetAttributes(run) as NSDictionary
            let used = attributes[kCTFontAttributeName as String] as! CTFont
            return CTFontCopyPostScriptName(used) as String != "LastResort"
        }
        return drawn ? 1 : 0
    }

    private static func session(_ database: URL) -> OpaquePointer? {
        if let ready = sessions[database.path] { return ready }
        if let next = retry[database.path], Date() < next { return nil }
        if let data, let loaded = bytes ?? (try? NSData(contentsOf: data, options: .mappedIfSafe)) {
            bytes = loaded
            var opened: OpaquePointer?
            if lime_emoji_open(loaded.bytes.assumingMemoryBound(to: UInt8.self), loaded.length, &opened).code == LIME_OK,
               let session = opened {
                _ = lime_emoji_filter(session, { _, row in EmojiList.canDraw(row!.pointee.emoji) }, nil)
                sessions[database.path] = session
                return session
            }
        }
        for file in [database, installed].compactMap({ $0 }) {
            // Read only: the installed database is part of the signed application.
            guard let model = file.path.withText({ lime_model_open($0, LimeDeskText(), 1, 0) }) else { continue }
            defer { lime_model_close(model) }
            if let opened = lime_model_emoji_open(model) {
                let session = OpaquePointer(opened)
                // As DIME 2, an emoji that the system cannot draw is in no list.
                _ = lime_emoji_filter(session, { _, row in EmojiList.canDraw(row!.pointee.emoji) }, nil)
                sessions[database.path] = session
                return session
            }
        }
        retry[database.path] = Date().addingTimeInterval(60)
        return nil
    }
}

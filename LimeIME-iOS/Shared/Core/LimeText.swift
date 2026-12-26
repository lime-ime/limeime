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

/// The 繁簡 conversion of lime-core. The rules are in native/lime-core/include/lime_text.h. LimeText.java is the same for Android.
enum LimeText {
    /// Only for the output. The search and the learning always get the original text. All threads can call it, also the main thread.
    /// After an error, the result is the original text, so the user never loses a text.
    /// It knows words, so it needs the complete text in one call: 头 and 发 in two calls give 頭 and 發, and not 頭髮.
    /// - Parameter direction: the option han_convert_option: 0 no change, 1 繁 to 簡, 2 簡 to 繁
    static func convert(_ text: String, _ direction: Int) -> String {
        guard direction != 0, !text.isEmpty, LimeCore.hasRightVersion else { return text }
        let direction = Int32(clamping: direction)
        let input = text.utf8.map { CChar(bitPattern: $0) }
        return input.withUnsafeBufferPointer { input in
            let input = LimeUtf8(data: input.baseAddress, size: input.count)
            var size = 0
            // It gives the size, and an error because there is no buffer.
            _ = lime_han_convert_words(direction, input, nil, 0, &size)
            guard size > 0 else { return text }
            var output = [CChar](repeating: 0, count: size)
            guard lime_han_convert_words(direction, input, &output, output.count, &size).code == LIME_OK else { return text }
            return String(decoding: output.prefix(size).lazy.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }
    }
}

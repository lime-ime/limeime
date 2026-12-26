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

package org.limeime.core;

import androidx.annotation.Nullable;

/** The 繁簡 conversion of lime-core. The rules are in native/lime-core/include/lime_text.h. LimeText.swift is the same for iOS. */
public final class LimeText {
    static {
        System.loadLibrary("limecore");
    }

    private LimeText() {
    }

    /**
     * Only for the output. The search and the learning always get the original text. All threads can call it, also the main thread.
     * It knows words, so it needs the complete text in one call: 头 and 发 in two calls give 頭 and 發, and not 頭髮.
     *
     * @param direction the option han_convert_option: 0 no change, 1 繁 to 簡, 2 簡 to 繁
     * @return the original text after an error, so the user never loses a text
     */
    public static String convert(String text, int direction) {
        String converted = direction == 0 || text.isEmpty() ? null : convert(direction, text);
        return converted == null ? text : converted;
    }

    /** @return null after an error, for example a wrong direction or a half character */
    @Nullable
    private static native String convert(int direction, String text);
}

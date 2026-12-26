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

import androidx.annotation.WorkerThread;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;

/**
 * The phrases that the user adds with 記住新詞 or removes with ×, in lime.db. The rules are in native/lime-core/include/lime_phrases.h.
 * LimeLearn.swift has the same for iOS. Not in a transaction of LIME.
 */
@WorkerThread
public final class LimePhrases {
    static {
        System.loadLibrary("limecore");
    }

    private LimePhrases() {
    }

    /** One character and its complete code in the table, or "" if the code is not known */
    public static final class Unit {
        public final String key, character;

        public Unit(String key, String character) {
            this.key = key;
            this.character = character;
        }

        @Override
        public boolean equals(Object other) {
            return other instanceof Unit && ((Unit) other).key.equals(key) && ((Unit) other).character.equals(character);
        }

        @Override
        public int hashCode() {
            return Objects.hash(key, character);
        }

        @Override
        public String toString() {
            return character + "/" + key;
        }
    }

    /**
     * Also for a phrase that the user removed. It counts as one use too, so that it is stronger than a phrase that LIME learned once.
     *
     * @throws LimeLd.Failure {@link LimeCore#ARGUMENT}: not 2 to 8 characters with a Chinese one, or a Chinese character without a code
     */
    public static void add(List<Unit> units, String table, File database) throws LimeLd.Failure {
        LimeLd.check(call(units, table, database, true));
    }

    /** The search does not give the text any more, for all keys and in each table, and the learning does not bring it back. */
    public static void block(String text, String table, File database) throws LimeLd.Failure {
        List<Unit> units = new ArrayList<>();
        for (String character : characters(text)) units.add(new Unit("", character));
        LimeLd.check(call(units, table, database, false));
    }

    /**
     * The text has a Chinese character, so 記住新詞 and the learning can take it. The definition is the one of lime_learn.h, also with the
     * characters for private use, because tables of 注音 have some.
     */
    public static boolean hasChinese(String text) {
        return text != null && text.codePoints().anyMatch(c -> c >= 0x3400 && c <= 0x4DBF || c >= 0x4E00 && c <= 0x9FFF || c == 0x3007
                || c >= 0xE000 && c <= 0xFAFF || c >= 0x20000 && c <= 0x3FFFF || c >= 0xF0000);
    }

    /** Also for characters above U+FFFF */
    public static List<String> characters(String text) {
        List<String> list = new ArrayList<>();
        for (int i = 0; i < text.length(); i += Character.charCount(text.codePointAt(i))) {
            list.add(new String(Character.toChars(text.codePointAt(i))));
        }
        return list;
    }

    private static long call(List<Unit> units, String table, File database, boolean add) {
        byte[][] texts = new byte[2 * units.size()][];
        for (int i = 0; i < units.size(); i++) {
            texts[2 * i] = units.get(i).key.getBytes(StandardCharsets.UTF_8);
            texts[2 * i + 1] = units.get(i).character.getBytes(StandardCharsets.UTF_8);
        }
        return change(LimeLd.path(database), table.getBytes(StandardCharsets.UTF_8), texts, add);
    }

    /** @param texts the key and the character of each unit */
    private static native long change(byte[] database, byte[] table, byte[][] texts, boolean add);
}

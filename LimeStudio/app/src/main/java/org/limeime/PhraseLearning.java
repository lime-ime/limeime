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


package org.limeime;

import org.limeime.data.Mapping;

import java.util.List;
import java.util.Locale;
import java.util.function.BiConsumer;
import java.util.function.Function;

/** Stateless LD/QP rules shared by the commit and learning paths. */
final class PhraseLearning {
    private PhraseLearning() {}

    /**
     * The number of typed keys that belong to a picked code, with their tones.
     *
     * @param input the typed keys as standard keys
     * @param last  the keys that count, from {@link org.limeime.limedb.LimeDB#lastTones}
     */
    static int consumed(String code, String input, String last) {
        int end = consumed(code, last), keys = input.length();
        // The tones that were replaced stand before their last tone, so the keys are compared from the end.
        for (int kept = last.length(); kept > end; keys--) {
            if (input.charAt(keys - 1) == last.charAt(kept - 1)) kept--;
        }
        return keys;
    }

    static int consumed(String code, String input) {
        int end = matched(code, input);
        // A tone belongs to the character before it, so it never stays alone.
        boolean tone = end > 0 && end < input.length() && "3467".indexOf(input.charAt(end)) >= 0
                && "3467 ".indexOf(input.charAt(end - 1)) < 0;
        return tone ? end + 1 : end;
    }

    private static int matched(String code, String input) {
        if (code == null || code.isEmpty()) return input.length();
        String plain = withoutTones(code);
        if (code.equals(plain)) {
            // Learned rows omit tones. Count the corresponding physical keys.
            int matched = 0;
            for (int i = 0; i < input.length(); i++) {
                char key = input.charAt(i);
                if (key == ' ' && matched == code.length()) return i; // Host trims the separator.
                if ("3467 ".indexOf(key) >= 0) continue;
                if (matched == code.length()) return i;
                if (key != code.charAt(matched)) return code.length();
                matched++;
            }
            // Every typed key belongs to the phrase, even if it has more characters than were typed.
            return input.length();
        }
        if (input.startsWith(code)) return code.length();
        return !plain.isEmpty() && input.startsWith(plain) ? plain.length() : input.length();
    }

    static boolean hasRemainder(CharSequence input, int consumed) {
        return consumed < input.length()
                && (input.length() - consumed > 1 || input.charAt(consumed) != ' ');
    }

    static String withoutTones(String code) {
        return code.replaceAll("[3467 ]", "");
    }

    static boolean validSecond(Mapping second) {
        return second.isExactMatchToCodeRecord() || second.isPartialMatchToCodeRecord()
                || second.isRelatedPhraseRecord() || second.isChinesePunctuationSymbolRecord()
                || second.isEmojiRecord();
    }

    // Validate the entire phrase before emitting either code. A failed lookup
    // invalidates only this phrase, never the rest of the session.
    static void learn(List<Mapping> phrase, boolean phonetic,
                      Function<String, List<Mapping>> lookup, BiConsumer<String, String> save) {
        if (phrase == null || phrase.size() < 2 || phrase.size() > 4) return;
        StringBuilder word = new StringBuilder();
        StringBuilder full = new StringBuilder();
        StringBuilder quick = new StringBuilder();
        int length = 0;
        for (Mapping unit : phrase) {
            if (unit == null || unit.getWord() == null || unit.getWord().isEmpty()
                    || unit.isComposingCodeRecord() || unit.isEnglishSuggestionRecord()) return;
            String part = unit.getWord();
            if (word.length() == 0 && part.equals(unit.getCode())) return;
            int count = part.codePointCount(0, part.length());
            length += count;
            if (length > 4) return;
            word.append(part);
            for (int i = 0; i < part.length();) {
                int end = part.offsetByCodePoints(i, 1);
                String code = unit.getCode();
                // Partial matches carry the selected database row's full reading.
                if (count > 1 || unit.getId() == null || unit.isRelatedPhraseRecord()
                        || code == null || code.isEmpty()) {
                    List<Mapping> rows = lookup.apply(part.substring(i, end));
                    if (rows == null || rows.isEmpty() || rows.get(0) == null) return;
                    code = rows.get(0).getCode();
                }
                if (code == null || code.isEmpty()) return;
                full.append(code);
                quick.append(code.charAt(0));
                i = end;
            }
        }
        String ld = full.toString().toLowerCase(Locale.US);
        if (phonetic) ld = withoutTones(ld);
        if (ld.length() > 1) save.accept(ld, word.toString());
        String qp = quick.toString().toLowerCase(Locale.US);
        if (phonetic && qp.length() > 1 && !qp.equals(ld)) save.accept(qp, word.toString());
    }
}

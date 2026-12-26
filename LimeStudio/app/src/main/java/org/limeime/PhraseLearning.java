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

import java.util.Arrays;
import java.util.List;
import java.util.Locale;
import java.util.function.BiConsumer;
import java.util.function.Function;

/** Stateless LD/QP rules shared by the commit and learning paths. */
public final class PhraseLearning {
    private PhraseLearning() {}

    static boolean hasRemainder(CharSequence input, int consumed) {
        return consumed < input.length()
                && (input.length() - consumed > 1 || input.charAt(consumed) != ' ');
    }

    static String withoutTones(String code) {
        return code.replaceAll("[3467 ]", "");
    }

    /**
     * The keys of each character of a result of lime-core.
     *
     * @param code the keys that a pick takes, as keys of the table
     * @param cuts the number of keys of each character, or empty
     * @param phonetic the tones are no part of the code of a phrase
     * @param unfinished the user did not type all keys of the last character
     */
    public static String[] readings(String word, String code, int[] cuts, boolean phonetic, boolean unfinished) {
        String[] readings = new String[word.codePointCount(0, word.length())];
        Arrays.fill(readings, "");
        if (readings.length == 1) {
            if (!unfinished) readings[0] = phonetic ? withoutTones(code) : code;
        } else if (cuts.length == readings.length) {
            for (int i = 0, start = 0; i < cuts.length && start + cuts[i] <= code.length(); start += cuts[i++]) {
                String part = code.substring(start, start + cuts[i]);
                if (i < cuts.length - 1 || !unfinished) readings[i] = phonetic ? withoutTones(part) : part;
            }
        }
        return readings;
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
            String[] readings = unit.getReadings();
            for (int i = 0, n = 0; i < part.length(); n++) {
                int end = part.offsetByCodePoints(i, 1);
                // A character can have several readings. The right one is the one that the user typed.
                boolean typed = readings != null && n < readings.length && !readings[n].isEmpty();
                String code = typed ? readings[n] : unit.getCode();
                // Partial matches carry the selected database row's full reading.
                if (!typed && (count > 1 || unit.getId() == null || unit.isRelatedPhraseRecord()
                        || code == null || code.isEmpty())) {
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

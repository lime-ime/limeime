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

package org.limeime.limedb;

import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;

/**
 * The base scores of a text import, for one file. A row without a base score gets the score of its word, but never more
 * than a row before it with the same code: LIME sorts by the score, and the order of the file must stay (#91).
 * CIN_LIME_SPEC 2.5.1; ImportScores in LimeDB.swift must do the same.
 */
public final class ImportScores {
    /** Smart input uses no word below this score. */
    private static final int LOWEST_FIRST_SCORE = 2;

    private final Map<String, Integer> lowest = new HashMap<>();
    private final Set<String> codesWithPhrase = new HashSet<>();

    /**
     * To be called for each row, in the order of the file.
     *
     * @param given true if the file has a base score for this row. It is never changed, also when it is 0.
     * @param score the score in the file, or else the score of the word
     * @return the score to save
     */
    public int next(String code, String word, boolean given, int score) {
        Integer limit = lowest.get(code);
        boolean single = word.codePointCount(0, word.length()) == 1;
        if (!given) {
            if (limit == null) score = Math.max(score, LOWEST_FIRST_SCORE);
            // LIME shows single characters with a score before every phrase of the code.
            else if (single && codesWithPhrase.contains(code)) score = 0;
            else score = Math.min(score, limit);
        }
        if (limit == null || score < limit) lowest.put(code, score);
        if (!single) codesWithPhrase.add(code);
        return score;
    }
}

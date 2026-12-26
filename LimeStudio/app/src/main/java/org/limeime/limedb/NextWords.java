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

import android.content.Context;
import android.util.Log;

import androidx.annotation.Nullable;
import androidx.annotation.VisibleForTesting;

import org.limeime.R;
import org.limeime.global.LIME;

import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.List;
import java.util.zip.GZIPInputStream;

/**
 * What LIME does itself for the next words of lime-core: the text before the cursor, and the list of the pairs that LIME supplied in
 * {@code related}. lime-core reads the pairs of the user itself. NextWords.swift is the same for iOS. See
 * LIME7.md.
 */
public final class NextWords {
    private static final String TAG = "NextWords";

    private NextWords() {
    }

    /** A commit of LIME: the word, and what the application got after a 繁簡 conversion */
    public static final class Commit {
        final String word, shown;

        public Commit(String word, String shown) {
            this.word = word;
            this.shown = shown;
        }
    }

    /**
     * The original text before the cursor. The field can have a text that LIME converted, or no text at all.
     *
     * @param field       the text before the cursor, or null
     * @param commits     the last commits, the newest one last. Never empty.
     * @param isConverted the 繁簡 conversion is on. Then only the commits of LIME are the original text.
     */
    public static String textBefore(@Nullable CharSequence field, List<Commit> commits, boolean isConverted) {
        Commit last = commits.get(commits.size() - 1);
        String rest = field == null ? "" : field.toString();
        // Some fields change the text, or tell it too late.
        if (!rest.endsWith(last.shown)) return last.word;
        if (!isConverted) return rest;
        StringBuilder text = new StringBuilder();
        for (int i = commits.size() - 1; i >= 0 && !rest.isEmpty() && rest.endsWith(commits.get(i).shown); i--) {
            text.insert(0, commits.get(i).word);
            rest = rest.substring(0, rest.length() - commits.get(i).shown.length());
        }
        return text.toString();
    }

    /** So many characters of the field are enough. */
    public static final int FIELD_LENGTH = 20;

    /**
     * Something else came into the field between the last two picks, for example typed letters, an emoji of the panel or a line break, or
     * the pick before is not there any more.
     *
     * @param field the text before the cursor, or null
     * @param shown what the application got since the pick before the last one, with both
     * @param last  the last text of it
     * @return false also if the field does not tell its text, or tells it too late
     */
    public static boolean endsChain(@Nullable CharSequence field, String shown, String last) {
        if (field == null || last.isEmpty()) return false;
        String text = field.toString();
        return text.endsWith(last) && !text.endsWith(shown.substring(Math.max(0, shown.length() - FIELD_LENGTH)));
    }

    static int length(String text) {
        return text.codePointCount(0, text.length());
    }

    /** The last {@code count} characters */
    static String end(String text, int count) {
        return text.substring(text.offsetByCodePoints(text.length(), -Math.min(count, length(text))));
    }

    /**
     * All pairs that LIME supplied since 2015, with their numbers. A pair without a use belongs to the user if it is not here, for example
     * after an import or a change on the page of the related words. Only a hash of each line stays in the memory, 1.3 MB.
     */
    @VisibleForTesting
    public static final class Supplied {
        private static final long START = 0xcbf29ce484222325L, STEP = 0x100000001b3L;
        private static long[] lines;

        private Supplied() {
        }

        /** The first call reads the file. */
        public static synchronized boolean has(Context context, String first, String second, int number) {
            if (lines == null) {
                try (InputStream input = new GZIPInputStream(context.getResources().openRawResource(R.raw.related_released))) {
                    lines = read(input);
                } catch (IOException e) {
                    Log.e(TAG, "No list of the supplied pairs. All pairs count as those of the user.", e);
                    lines = new long[0];
                }
            }
            long hash = START;
            for (byte one : (first + "\t" + second + "\t" + number).getBytes(StandardCharsets.UTF_8)) hash = (hash ^ one & 0xFF) * STEP;
            return Arrays.binarySearch(lines, hash) >= 0;
        }

        private static long[] read(InputStream input) throws IOException {
            long[] found = new long[1 << 18];
            int count = 0;
            long hash = START;
            byte[] part = new byte[1 << 15];
            for (int size; (size = input.read(part)) >= 0; ) {
                for (int i = 0; i < size; i++) {
                    if (part[i] != '\n') {
                        hash = (hash ^ part[i] & 0xFF) * STEP;
                        continue;
                    }
                    if (count == found.length) found = Arrays.copyOf(found, 2 * count);
                    found[count++] = hash;
                    hash = START;
                }
            }
            if (hash != START) {
                if (count == found.length) found = Arrays.copyOf(found, count + 1);
                found[count++] = hash;
            }
            found = Arrays.copyOf(found, count);
            Arrays.sort(found);
            return found;
        }
    }
}

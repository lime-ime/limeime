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

import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertTrue;

import android.content.Context;
import android.database.Cursor;
import org.sqlite.database.sqlite.SQLiteDatabase;
import android.os.SystemClock;
import android.util.Log;

import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.limeime.core.LimeEmoji;
import org.limeime.core.LimeText;
import org.limeime.data.Mapping;
import org.limeime.limedb.LimeDB;

import java.io.BufferedReader;
import java.io.File;
import java.io.IOException;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;

/**
 * 繁簡 and the emoji of lime-core. LimeTextTest.swift has the same tests for iOS, with the same three files of expected results. See
 * LIME7.md.
 */
@RunWith(AndroidJUnit4.class)
public class LimeTextTest {
    /** Most are the results of LIME 6. The file explains its fields. */
    private static final String CASES = "lime_text_cases.txt";
    /** The results of lime-core for the names of countries, where LIME 7 differs from LIME 6 */
    private static final String FLAG_CASES = "emoji_flag_cases.txt";
    /** The words and sentences of lime-core for 繁簡 */
    private static final String HAN_EXAMPLES = "han_words_examples.txt";
    private static final int TO_SIMPLIFIED = 1, TO_TRADITIONAL = 2;
    private static final int[] GROUP_SIZES = {171, 388, 160, 131, 219, 85, 266, 224, 270};

    private LimeDB datasource;
    private LimeEmoji emoji;
    private final List<Object[]> usedBefore = new ArrayList<>();

    @Before
    public void setUp() throws Exception {
        Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        datasource = DBServer.getInstance(context).datasource;
        datasource.whileClosed(live -> edit(live, db -> {
            db.execSQL("CREATE TABLE IF NOT EXISTS emoji_user (value TEXT PRIMARY KEY REFERENCES emoji_data(value), last_used INTEGER,"
                    + " use_count INTEGER NOT NULL DEFAULT 0)");
            try (Cursor cursor = db.rawQuery("SELECT value,last_used,use_count FROM emoji_user", null)) {
                while (cursor.moveToNext()) {
                    usedBefore.add(new Object[]{cursor.getString(0), cursor.isNull(1) ? null : cursor.getLong(1), cursor.getLong(2)});
                }
            }
            db.execSQL("DELETE FROM emoji_user");
        }));
        emoji = LimeEmoji.get(context);
        assertNotNull("emoji.bin is not in the app", emoji);
        // The results must not depend on this phone.
        emoji.showOnly(any -> true);
    }

    @After
    public void tearDown() throws Exception {
        if (emoji != null) emoji.showOnly(LimeEmoji::canShow);
        datasource.whileClosed(live -> edit(live, db -> {
            db.execSQL("DELETE FROM emoji_user");
            for (Object[] row : usedBefore) db.execSQL("INSERT INTO emoji_user(value,last_used,use_count) VALUES(?,?,?)", row);
        }));
    }

    @Test(timeout = 60000)
    public void conversionGivesTheExpectedResults() throws Exception {
        int count = 0;
        for (String[] fields : cases(CASES, "han")) {
            assertEquals(fields[1] + " " + fields[2], fields[3], datasource.hanConvert(fields[2], Integer.parseInt(fields[1])));
            count++;
        }
        assertEquals(61, count);
    }

    @Test(timeout = 60000)
    public void conversionKnowsTheWordsOfLimeCore() throws Exception {
        List<String> wrong = new ArrayList<>();
        int[] counts = new int[3];
        int direction = 0;
        for (String line : lines(HAN_EXAMPLES)) {
            if (line.startsWith("[")) direction = line.startsWith("[繁") ? TO_SIMPLIFIED : TO_TRADITIONAL;
            if (direction == 0 || line.isEmpty() || line.startsWith("#") || line.startsWith("[")) continue;
            for (String entry : line.split(" ")) {
                // Without a > the text stays as it is.
                String[] example = entry.split(">");
                String expected = example[example.length - 1], result = datasource.hanConvert(example[0], direction);
                if (!result.equals(expected)) wrong.add(example[0] + ": " + result + ", not " + expected);
                counts[direction]++;
            }
        }
        assertEquals(Collections.emptyList(), wrong);
        assertArrayEquals(new int[]{0, 149, 549}, counts);
    }

    /** Only for the log. The user waits for the conversion of each picked word. */
    @Test(timeout = 60000)
    public void conversionWritesItsTimeIntoTheLog() {
        String phrase = "干净的头发", text = repeat("他随着音乐看着荧幕，", 100);
        for (String one : new String[]{phrase, text}) {
            long[] times = new long[200];
            for (int i = 0; i < times.length; i++) {
                long start = System.nanoTime();
                String converted = LimeText.convert(one, TO_TRADITIONAL);
                times[i] = System.nanoTime() - start;
                assertEquals(one.length(), converted.length());
            }
            long first = times[0];
            Arrays.sort(times);
            Log.i("LimeTextTest", "繁簡 of " + one.length() + " characters: first " + first / 1000 + ", middle " + times[100] / 1000
                    + ", slowest " + times[199] / 1000 + " microseconds");
        }
    }

    /** Each text that the conversion cannot change stays as it is. The user must never lose a text. */
    @Test(timeout = 60000)
    public void conversionNeverLosesAText() {
        for (int option : new int[]{0, TO_SIMPLIFIED, TO_TRADITIONAL, 3, -1}) assertEquals("", LimeText.convert("", option));
        assertEquals("a wrong option", "頭髮", LimeText.convert("頭髮", 3));
        assertEquals("a wrong option", "頭髮", LimeText.convert("頭髮", -1));
        assertEquals("half a character", "頭髮\uD83D", LimeText.convert("頭髮\uD83D", TO_SIMPLIFIED));
        assertEquals("头\0发", LimeText.convert("頭\0髮", TO_SIMPLIFIED));
        // The sizes around the buffer for a short text
        for (int length : new int[]{1, 63, 64, 65, 127, 128, 129, 255, 256, 257, 20000}) {
            assertEquals(repeat("发", length), LimeText.convert(repeat("發", length), TO_SIMPLIFIED));
            assertEquals(repeat("𠮷", length), LimeText.convert(repeat("𠮷", length), TO_TRADITIONAL));
        }
    }

    @Test(timeout = 60000)
    public void emojiGiveTheExpectedResults() throws Exception {
        int count = 0;
        for (String mode : new String[]{"candidate", "panel"}) {
            for (String[] fields : cases(CASES, mode)) {
                check(mode, fields[1], fields[2], fields[3]);
                count++;
            }
        }
        assertEquals(40, count);
    }

    @Test(timeout = 60000)
    public void namesOfCountriesGiveTheResultsOfLimeCore() throws Exception {
        int count = 0;
        for (String mode : new String[]{"candidate", "panel"}) {
            for (String[] fields : cases(FLAG_CASES, mode)) {
                boolean hasFlags = fields[3].equals("-");
                emoji.showOnly(one -> hasFlags || !isFlagOfCountry(one));
                check(mode, fields[1], fields[2], fields[4]);
                count++;
            }
        }
        assertEquals(108, count);
    }

    @Test(timeout = 60000)
    public void groupsHaveEveryEmojiOneTime() throws Exception {
        List<List<String>> pages = datasource.loadEmojiCategoryPages();
        assertEquals(LimeEmoji.GROUPS, pages.size());
        HashSet<String> all = new HashSet<>();
        int count = 0;
        for (String[] fields : cases(CASES, "group")) {
            List<String> page = pages.get(Integer.parseInt(fields[1]));
            assertEquals(Integer.parseInt(fields[2]), page.size());
            assertEquals(GROUP_SIZES[count++], page.size());
            assertEquals(fields[3], page.get(0));
            assertEquals(fields[4], page.get(page.size() - 1));
            all.addAll(page);
        }
        assertEquals(LimeEmoji.GROUPS, count);
        assertEquals(1914, all.size());
        assertEquals("a wrong group", Collections.emptyList(), emoji.group(9));
    }

    @Test(timeout = 60000)
    public void emojiThatThePhoneCannotShowAreInNoList() {
        datasource.recordEmojiUsage("🛬", 1000L);
        datasource.recordEmojiUsage("🐯", 500L);
        emoji.showOnly(one -> !one.equals("🛬") && !one.equals("✈️"));
        assertEquals(Collections.singletonList("🐯"), recent());
        assertEquals(Arrays.asList("🧑‍✈️", "🛫", "😘", "👨‍✈️", "👩‍✈️", "🕊️"), candidates("飛機").subList(0, 6));
        assertEquals("the place of a hidden one is not lost", 8, candidates("飛機").size());
        assertEquals(Arrays.asList("🧑‍✈️", "🛫"), words(datasource.searchEmoji("飛機", LimeDB.EmojiLocale.TW, 80)));
        assertEquals(GROUP_SIZES[4] - 2, datasource.loadEmojiCategoryPages().get(4).size());

        emoji.showOnly(any -> false);
        assertEquals("a phone without 😀 gives no true answer, so LIME shows all", Arrays.asList("🛬", "🐯"), recent());
        assertEquals(GROUP_SIZES[4], datasource.loadEmojiCategoryPages().get(4).size());
    }

    @Test(timeout = 60000)
    public void thePhoneSaysWhatItCanShow() {
        for (String one : new String[]{"😀", "❤️", "❤", "🇹🇼", "👩‍✈️", "#️⃣"}) assertTrue(one, LimeEmoji.canShow(one));
        // No font has the first one, and the second one is two pictures beside each other.
        for (String one : new String[]{"\uDBFF\uDFFD", "👨‍🐯"}) assertFalse(one, LimeEmoji.canShow(one));

        long start = SystemClock.elapsedRealtime();
        emoji.showOnly(LimeEmoji::canShow);
        long time = SystemClock.elapsedRealtime() - start;
        int count = 0;
        for (List<String> page : datasource.loadEmojiCategoryPages()) count += page.size();
        Log.i("LimeTextTest", "this phone shows " + count + " of 1914 emoji, asked in " + time + " ms");
        // Android 7.1 is the oldest one for LIME.
        assertTrue("only " + count, count > 1000);
    }

    @Test(timeout = 60000)
    public void oddTextGivesNoEmojiAndNoError() {
        for (String text : new String[]{"", " ", "\0", "\n", "\uD83D", "，。", "%", "\"", "*"}) {
            assertEquals(text, Collections.emptyList(), emoji.candidates(text, 8));
            assertEquals(text, Collections.emptyList(), emoji.panel(text, 8));
        }
        assertEquals("a word of FTS is a normal word", emoji.panel("or", 8), emoji.panel("OR", 8));
        // A user can paste a long text into the search field.
        assertEquals(Collections.emptyList(), emoji.panel(repeat("飛機", 50000), 8));
        assertEquals("the end is cut in the middle of a character", Collections.emptyList(), emoji.panel("x" + repeat("𠮷", 100), 8));
    }

    @Test(timeout = 60000)
    public void whatTheUserPicksChangesTheOrderAtOnce() throws Exception {
        assertEquals(Collections.emptyList(), recent());
        assertEquals("🧑‍✈️", candidates("飛機").get(0));

        datasource.recordEmojiUsage("🛬", 1000L);
        assertEquals("🛬", candidates("飛機").get(0));
        datasource.recordEmojiUsage("✈️", 2000L);
        datasource.recordEmojiUsage("🛬", 3000L);
        datasource.recordEmojiUsage("🐯", 2500L);

        assertEquals(Arrays.asList("🛬", "🐯", "✈️"), recent());
        assertEquals(Arrays.asList("🛬", "✈️", "🧑‍✈️", "🛫"), candidates("飛機").subList(0, 4));
        assertEquals(Arrays.asList("🛬", "✈️", "🧑‍✈️", "🛫"), words(datasource.searchEmoji("飛機", LimeDB.EmojiLocale.TW, 80)));
        assertEquals(Collections.singletonList("🛬"), words(datasource.loadRecentEmoji(1)));
        assertEquals(Arrays.asList("✈️|2000|1", "🐯|2500|1", "🛬|3000|2"), usedRows());
    }

    /** A later version of LIME can know it. */
    @Test(timeout = 60000)
    public void emojiThatLimeCoreDoesNotKnowKeepsItsCount() throws Exception {
        datasource.recordEmojiUsage("🂡", 1000L);
        datasource.recordEmojiUsage("🂡", 2000L);
        datasource.recordEmojiUsage("🐯", 1500L);

        assertEquals(Collections.singletonList("🐯"), recent());
        assertEquals(Arrays.asList("🐯|1500|1", "🂡|2000|2"), usedRows());
    }

    /** After a restore, the recent emoji are the ones of the backup. */
    @Test(timeout = 60000)
    public void newFileBringsItsRecentEmoji() throws Exception {
        datasource.recordEmojiUsage("🐯", 1000L);
        assertEquals(Collections.singletonList("🐯"), recent());

        datasource.whileClosed(live -> edit(live, db -> db.execSQL("UPDATE emoji_user SET value = '🛬'")));

        assertEquals(Collections.singletonList("🛬"), recent());
        assertEquals("🛬", candidates("飛機").get(0));

        // An older database does not have the table before the first use.
        datasource.whileClosed(live -> edit(live, db -> db.execSQL("DROP TABLE emoji_user")));
        assertEquals(Collections.emptyList(), recent());
        datasource.recordEmojiUsage("🐯", 1000L);
        assertEquals(Collections.singletonList("🐯"), recent());
    }

    private static boolean isFlagOfCountry(String emoji) {
        int first = emoji.codePointAt(0);
        // Two letters, or the black flag with the tags of England, Scotland or Wales
        return first >= 0x1F1E6 && first <= 0x1F1FF || first == 0x1F3F4 && emoji.codePointCount(0, emoji.length()) > 4;
    }

    private void check(String mode, String text, String used, String expected) {
        List<String> picks = list(used);
        long[] times = new long[picks.size()];
        for (int i = 0; i < times.length; i++) times[i] = 1000 - i;
        emoji.setUsed(picks, times);
        List<String> found = mode.equals("panel") ? emoji.panel(text, 8) : emoji.candidates(text, 8);
        assertEquals(mode + " " + text + " after " + used, list(expected), found);
    }

    private List<String> candidates(String text) {
        return words(datasource.findEmojiForCandidate(text, LimeDB.EmojiLocale.TW, 8));
    }

    private List<String> recent() {
        return words(datasource.loadRecentEmoji(32));
    }

    private List<String> usedRows() throws IOException {
        List<String> rows = new ArrayList<>();
        datasource.whileClosed(live -> edit(live, db -> {
            try (Cursor cursor = db.rawQuery("SELECT value||'|'||last_used||'|'||use_count FROM emoji_user ORDER BY last_used", null)) {
                while (cursor.moveToNext()) rows.add(cursor.getString(0));
            }
        }));
        return rows;
    }

    private interface Change {
        void run(SQLiteDatabase db);
    }

    private static void edit(File file, Change change) {
        try (SQLiteDatabase db = SQLiteDatabase.openDatabase(file.getPath(), null, SQLiteDatabase.OPEN_READWRITE)) {
            change.run(db);
        }
    }

    private static List<String> words(List<Mapping> mappings) {
        List<String> words = new ArrayList<>();
        for (Mapping mapping : mappings) {
            assertTrue(mapping.isEmojiRecord());
            words.add(mapping.getWord());
        }
        return words;
    }

    private static List<String> list(String field) {
        return field.equals("-") ? Collections.emptyList() : Arrays.asList(field.split(" "));
    }

    private static String repeat(String text, int count) {
        StringBuilder all = new StringBuilder();
        for (int i = 0; i < count; i++) all.append(text);
        return all.toString();
    }

    private static List<String[]> cases(String file, String kind) throws IOException {
        List<String[]> cases = new ArrayList<>();
        for (String line : lines(file)) {
            String[] fields = line.split("\t", -1);
            if (fields[0].equals(kind)) cases.add(fields);
        }
        return cases;
    }

    private static List<String> lines(String file) throws IOException {
        List<String> lines = new ArrayList<>();
        try (BufferedReader reader = new BufferedReader(new InputStreamReader(
                InstrumentationRegistry.getInstrumentation().getContext().getAssets().open(file), StandardCharsets.UTF_8))) {
            for (String line; (line = reader.readLine()) != null; ) lines.add(line);
        }
        return lines;
    }
}

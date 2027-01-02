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
import static org.junit.Assert.*;
import static org.junit.Assume.assumeTrue;

import android.content.Context;
import android.content.SharedPreferences;
import org.sqlite.database.sqlite.SQLiteDatabase;

import androidx.preference.PreferenceManager;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.junit.AfterClass;
import org.junit.BeforeClass;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.limeime.data.Mapping;
import org.limeime.limedb.LimeDB;

import java.io.File;
import java.io.FileInputStream;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

/**
 * Issue 235: what Space, Enter, a symbol key and the end key write for numbers, English words and Chinese codes.
 * The tables, the related words and the English dictionary are the ones that LIME ships.
 */
@RunWith(AndroidJUnit4.class)
public class DefaultChoiceTest {
    private static final String[] TABLES = {"array10", "array", "cj", "scj", "dayi", "ez", "phonetic"};
    private static File savedDatabase;
    private static LimeDB db;
    private static SearchServer server;
    private static SharedPreferences prefs;
    private static String savedKeyboard;
    private static String savedSimilar;
    private static boolean savedSmart;
    private static boolean savedLearn;

    /** lime-core reads the tables and the model from lime.db itself, so they must be in the file. */
    @BeforeClass
    public static void openTables() throws Exception {
        assumeTrue("only a build with the language model has a search", BuildConfig.LIME7);
        Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        prefs = PreferenceManager.getDefaultSharedPreferences(context);
        savedKeyboard = prefs.getString("phonetic_keyboard_type", null);
        savedSimilar = prefs.getString("similiar_list", null);
        savedSmart = prefs.getBoolean("smart_chinese_input", true);
        savedLearn = prefs.getBoolean("learn_phrase", true);
        assertTrue(prefs.edit().putString("phonetic_keyboard_type", "phonetic").putString("similiar_list", "20")
                .putBoolean("learn_phrase", false).commit());
        db = DBServer.getInstance(context).datasource;
        db.whileClosed(live -> savedDatabase = LdSearchTest.saveLive(live));
        LdSearchTest.replaceLive(LdSearchTest.read(Lime6Seed.open()));
        try (SQLiteDatabase sql = SQLiteDatabase.openDatabase(LdSearchTest.live().getPath(), null, SQLiteDatabase.OPEN_READWRITE)) {
            for (String table : TABLES) {
                File file = new File(context.getCacheDir(), "choice-" + table + ".db");
                LdExamples.unzipDictionary(table + ".zip", file);
                sql.execSQL("ATTACH DATABASE '" + file.getPath() + "' AS choice");
                sql.execSQL("DELETE FROM main." + table);
                sql.execSQL("INSERT INTO main." + table + "(code,word,score,basescore) SELECT code,word,ifnull(score,0),ifnull(basescore,0)"
                        + " FROM choice." + table + " ORDER BY _id");
                sql.execSQL("DETACH DATABASE choice");
                assertTrue(file.delete());
            }
        }
        assertTrue(DBServer.getInstance(context).runFirstStart());
        server = new SearchServer(context);
    }

    @AfterClass
    public static void closeTables() throws Exception {
        if (server == null) return;
        server.initialCache();
        LdSearchTest.putLiveBack(savedDatabase);
        assertTrue(prefs.edit().putString("phonetic_keyboard_type", savedKeyboard).putString("similiar_list", savedSimilar)
                .putBoolean("smart_chinese_input", savedSmart).putBoolean("learn_phrase", savedLearn).commit());
    }

    /** Table, keys, and what is written with 智慧組詞 on and off. The keys after | stay in the input. */
    @Test(timeout = 120000)
    public void typedKeysAreWrittenWhereTheGuessWasWrong() throws Exception {
        check(true, new String[][]{
                {"array10", "12345", "12345", "12345"},
                {"array10", "0912345678", "0912345678", "0912345678"},
                {"array10", "2026", "2026", "乙|026"},
                {"array10", "38783", "測", "測"},
                {"array", "abcde", "abcde", "abcde"},
                {"array", "hello", "hello", "hello"},
                {"array", "server", "server", "server"},
                {"array", "iphone", "iphone", "iphone"},
                {"array", "iphon", "iphon", "iphon"},
                {"cj", "abcde", "abcde", "abcde"},
                {"cj", "server", "server", "server"},
                {"cj", "iphone", "iphone", "iphone"},
                {"scj", "server", "server", "server"},
                {"dayi", "12345", "12345", "12345"},
                {"dayi", "0912345678", "0912345678", "0912345678"},
                {"dayi", "hello", "hello", "hello"},
                {"ez", "0912345678", "0912345678", "0912345678"},
                {"phonetic", "hello", "hello", "hello"},
                {"phonetic", "server", "server", "server"},
        });
        assertTrue("servers stays on offer", words(type("cj", "server", true)).contains("servers"));
        assertFalse("智慧組詞 joins no characters that the model has no pair for", words(type("array10", "12345", true)).contains("㔿十石"));
    }

    /** The typed case is written. */
    @Test(timeout = 60000)
    public void capitalLettersAreWrittenAsTyped() throws Exception {
        check(true, new String[][]{
                {"cj", "Server", "Server", "Server"},
                {"cj", "SERVER", "SERVER", "SERVER"},
                {"array", "Hello", "Hello", "Hello"},
        });
    }

    /** A number or a word stays whole if a comma or a full stop follows. */
    @Test(timeout = 60000)
    public void commaAfterNumberOrWordKeepsTheTypedKeys() throws Exception {
        check(true, new String[][]{
                {"array10", "12345,", "12345,", "12345,"},
                {"array", "hello,", "hello,", "hello,"},
                {"array", "server.", "server.", "server."},
                {"cj", "hello,", "hello,", "hello,"},
                {"cj", "server,", "server,", "server,"},
                {"dayi", "hello,", "hello,", "hello,"},
                {"ez", "12345,", "12345,", "12345,"},
        });
    }

    /** In 注音 the first space can be a tone, so it is part of the input and is written after the word. */
    @Test(timeout = 60000)
    public void englishInPhoneticKeepsTheTypedSpace() throws Exception {
        check(true, new String[][]{
                {"phonetic", "hello ", "hello ", "hello "},
                {"phonetic", "server ", "server ", "server "},
                {"phonetic:eten", "hello", "hello", "hello"},
                {"phonetic:eten", "hello ", "hello ", "hello "},
                {"phonetic:hsu", "hello", null, "hello"},
                {"phonetic:hsu", "hello ", null, "hello "},
                {"phonetic:eten26", "hello", null, "hello"},
                {"phonetic:eten26", "hello ", null, "hello "},
        });
    }

    /** Whole codes, issues 50 and 96, and characters in a row. With 智慧組詞 off, only rows of the table count, as in LIME 6. */
    private static final String[][] CHINESE = {
            {"array10", "387833", "測", "測"},
            {"array10", ",", "，", "，"},
            {"array10", ".", "。", "。"},
            {"array10", "21548", "好人", "好|8"},
            {"array10", "0361986754", "中文字", null},
            {"cj", "onfvnd", "你好", null},
            {"cj", "ONFVND", "你好", null},
            {"cj", "amyoo", "是人", "是|o"},
            {"cj", "irevfno", "台灣人", null}, // Its average is exactly 200.
            {"scj", "vdo", "好像", null}, // o is a code of 像 too, and the model prefers this phrase.,
            {"scj", "jjnohegi", "輸入法", null},
            {"array", "lokjc", "我你", "我|kjc"},
            {"array", "kq.jfup", "使用者", null},
            {"dayi", "lga", "好人", "好|a"},
            {"dayi", "o1kxmg", "中文字", null},
            {"ez", "vbo", "好人", "好|o"},
            {"ez", "9d..7/", "9d..7/", null}, // A name that no source knows. It stays on offer.
            {"phonetic", "su3cl3", "你好", "你|cl3"},
            {"phonetic", "w96j0bp6", "台灣人", "台|j0bp6"},
            {"phonetic", "56j4", null, "直|j4"},
            {"phonetic:eten", "ne3hz3", "你好", "你|hz3"},
    };

    @Test(timeout = 120000)
    public void chineseStaysWhereTheGuessWasRight() throws Exception {
        check(false, CHINESE);
    }

    @Test(timeout = 120000)
    public void endKeyWritesWhatSpaceWrites() throws Exception {
        check(true, CHINESE);
    }

    /** The related table has 台灣 136838 and 臺灣 24053 times, so 台灣人 comes first. With 臺 the user still gets 臺灣人.
     * Three phrases are before 臺 (LIME 7), and the typed keys are the first record. */
    @Test(timeout = 60000)
    public void taiwanCanBeWrittenWithTheOtherCharacter() throws Exception {
        String input = "w96j0bp6";
        for (String word : new String[]{"臺", "灣", "人"}) {
            Mapping found = null;
            List<Mapping> list = type("phonetic", input, true);
            for (Mapping row : list.subList(0, Math.min(6, list.size()))) if (word.equals(row.getWord())) found = row;
            assertNotNull(word + " for " + input, found);
            input = input.substring(server.getRealCodeLength(found, input));
        }
        assertEquals("", input);
    }

    /** With 智慧組詞 off, a comma or a full stop does not change the guess for two characters. */
    @Test(timeout = 60000)
    public void commaAfterTwoCharactersKeepsTheFirst() throws Exception {
        check(false, new String[][]{
                {"cj", "amyoo,", null, "是|o,"},
                {"cj", "amyoo.", null, "是|o."},
                {"dayi", "kxa2,", null, "文|a2,"},
        });
    }

    /** With 智慧組詞 off, three characters that are no known phrase look like a number or a word. LIME writes the keys there, except in 注音. */
    @Test(timeout = 60000)
    public void threeCharactersNeedAKnownPhrase() throws Exception {
        check(true, new String[][]{
                {"cj", "ojlkbqjka", null, "ojlkbqjka"},
                {"array", "kq.jfup", null, "kq.jfup"},
                {"dayi", "o1kxmg", null, "o1kxmg"},
                {"ez", "9d..7/", null, "9d..7/"},
                {"array10", "0361986754", null, "0361986754"},
        });
    }

    /** With 智慧組詞 off, the setting for similar codes limits the rows that are not of the typed code, as in LIME 6. */
    @Test(timeout = 60000)
    public void similarCodesLimitTheRowsWithoutPhrases() throws Exception {
        try {
            for (int most : new int[]{0, 2}) {
                assertTrue(prefs.edit().putString("similiar_list", String.valueOf(most)).commit());
                int similar = 0;
                for (Mapping row : type("cj", "amyo", false)) if (row.isPartialMatchToCodeRecord()) similar++;
                assertEquals(most, similar);
            }
            // Without a row of the typed code, the rows of the longest start that has rows stay.
            assertTrue(prefs.edit().putString("similiar_list", "0").commit());
            check(false, new String[][]{{"cj", "amyoo", null, "是|o"}});
        } finally {
            assertTrue(prefs.edit().putString("similiar_list", "20").commit());
        }
    }

    /** A phrase that the user picked before is a row of the table. The related table does not know this one. */
    @Test(timeout = 60000)
    public void learnedPhraseStaysFirst() throws Exception {
        assertNull(db.isRelatedPhraseExist("㔿", "十石"));
        android.content.ContentValues row = new android.content.ContentValues();
        row.put("code", "12345");
        row.put("word", "㔿十石");
        row.put("score", 1);
        assertTrue(db.addRecord("array10", row) > 0);
        try {
            check(true, new String[][]{{"array10", "12345", "㔿十石", "㔿十石"}});
        } finally {
            db.deleteRecord("array10", "word = ?", new String[]{"㔿十石"});
        }
    }

    /** 選字排序 is its own setting: with 智慧組詞 off, a pick moves its row only with it on. */
    @Test(timeout = 60000)
    public void aPickMovesARowOnlyWithSort() throws Exception {
        try {
            assertTrue(prefs.edit().putBoolean("learning_switch", true).commit());
            Mapping picked = null;
            for (Mapping row : type("ez", "oy", false)) if ("令".equals(row.getWord())) picked = row;
            assertNotNull(picked);
            server.learnRelatedPhraseAndUpdateScore(picked);
            server.postFinishInput();
            long end = android.os.SystemClock.elapsedRealtime() + 10000;
            while (db.countRecords("ez", "code = 'oy' AND word = '令' AND score > 0", null) == 0
                    && android.os.SystemClock.elapsedRealtime() < end) Thread.sleep(50);
            assertEquals("令", words(type("ez", "oy", false)).get(1));
            assertTrue(prefs.edit().putBoolean("learning_switch", false).commit());
            assertEquals(Arrays.asList("仆", "令"), words(type("ez", "oy", false)).subList(1, 3));
        } finally {
            assertTrue(prefs.edit().remove("learning_switch").commit());
        }
    }

    private static void check(boolean endKey, String[][] cases) throws Exception {
        List<String> wrong = new ArrayList<>();
        for (String[] row : cases) {
            for (boolean smart : new boolean[]{true, false}) {
                String expected = row[smart ? 2 : 3], input = row[1];
                if (expected == null) continue;
                List<Mapping> list = type(row[0], input, smart);
                // Space, Enter and symbol keys take the highlighted record.
                Mapping highlighted = list.get(LIMEService.defaultHighlightedCandidateIndex(list, false));
                int length = Math.min(server.getRealCodeLength(highlighted, input), input.length());
                String written = highlighted.getWord() + (length < input.length() ? "|" + input.substring(length) : "");
                Mapping end = LIMEService.endkeyCommitCandidateForSuggestions(list);
                String name = row[0] + " " + input + (smart ? " on" : " off");
                if (!expected.equals(written)) wrong.add(name + ": " + written + ", not " + expected);
                if (endKey && (end == null || !end.getWord().equals(highlighted.getWord()))) {
                    wrong.add(name + ": the end key writes " + (end == null ? "nothing" : end.getWord()));
                }
            }
        }
        assertTrue(wrong.toString(), wrong.isEmpty());
    }

    /** Searches after every key, as the keyboard does. The 注音 layout can follow the table: phonetic:hsu. */
    private static List<Mapping> type(String table, String input, boolean smart) throws Exception {
        String[] parts = table.split(":");
        assertTrue(prefs.edit().putBoolean("smart_chinese_input", smart)
                .putString("phonetic_keyboard_type", parts.length > 1 ? parts[1] : "phonetic").commit());
        server.setTableName(parts[0], false, false);
        server.initialCache();
        List<Mapping> list = null;
        for (int end = 1; end <= input.length(); end++) list = server.getMappingByCode(input.substring(0, end), true, false);
        return list;
    }

    private static List<String> words(List<Mapping> list) {
        List<String> words = new ArrayList<>();
        for (Mapping mapping : list) words.add(mapping.getWord());
        return words;
    }
}

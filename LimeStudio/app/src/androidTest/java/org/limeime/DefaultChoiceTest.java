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

import android.content.Context;
import android.content.SharedPreferences;
import android.database.sqlite.SQLiteDatabase;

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
import java.io.FileOutputStream;
import java.io.InputStream;
import java.lang.reflect.Field;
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
    private static final List<File> files = new ArrayList<>();
    private static final List<String> lookups = new ArrayList<>();
    private static LimeDB db;
    private static SQLiteDatabase sql;
    private static SearchServer server;
    private static Object originalDb;
    private static SharedPreferences prefs;
    private static String savedKeyboard;
    private static String savedSimilar;
    private static boolean savedSmart;
    private static boolean savedLearn;

    @BeforeClass
    public static void openTables() throws Exception {
        Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        prefs = PreferenceManager.getDefaultSharedPreferences(context);
        savedKeyboard = prefs.getString("phonetic_keyboard_type", null);
        savedSimilar = prefs.getString("similiar_list", null);
        savedSmart = prefs.getBoolean("smart_chinese_input", true);
        savedLearn = prefs.getBoolean("learn_phrase", true);
        assertTrue(prefs.edit().putString("phonetic_keyboard_type", "phonetic").putString("similiar_list", "20")
                .putBoolean("learn_phrase", false).commit());
        db = new LimeDB(context) {
            @Override
            public List<Mapping> getMappingByCode(String code, boolean softKeyboard, boolean getAllRecords) {
                lookups.add(code);
                return super.getMappingByCode(code, softKeyboard, getAllRecords);
            }
        };
        sql = db.getWritableDatabase();
        for (String table : TABLES) {
            File file = new File(context.getCacheDir(), "choice-" + table + ".db");
            LDQPDictionaryTest.unzipDictionary(table + ".zip", file);
            attach(file, "choice_" + table, table);
        }
        File lime = new File(context.getCacheDir(), "choice-lime.db");
        try (InputStream in = context.getResources().openRawResource(R.raw.lime); FileOutputStream out = new FileOutputStream(lime)) {
            byte[] buffer = new byte[65536];
            for (int n; (n = in.read(buffer)) > 0; ) out.write(buffer, 0, n);
        }
        attach(lime, "choice_lime", "related");
        server = new SearchServer(context);
        Field adapter = SearchServer.class.getDeclaredField("dbadapter");
        adapter.setAccessible(true);
        originalDb = adapter.get(null);
        adapter.set(null, db);
    }

    /** A view hides the installed table for this connection only. */
    private static void attach(File file, String name, String table) {
        files.add(file);
        sql.execSQL("ATTACH DATABASE '" + file.getPath() + "' AS " + name);
        sql.execSQL("CREATE TEMP VIEW " + table + " AS SELECT * FROM " + name + "." + table);
    }

    @AfterClass
    public static void closeTables() throws Exception {
        server.initialCache();
        Field adapter = SearchServer.class.getDeclaredField("dbadapter");
        adapter.setAccessible(true);
        adapter.set(null, originalDb);
        for (String table : TABLES) {
            sql.execSQL("DROP VIEW temp." + table);
            sql.execSQL("DETACH DATABASE choice_" + table);
        }
        sql.execSQL("DROP VIEW temp.related");
        sql.execSQL("DETACH DATABASE choice_lime");
        for (File file : files) assertTrue(file.delete());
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
                {"array", "abcde", "叔小山門", "abcde"},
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
        assertTrue("a weak phrase stays on offer", words(type("array10", "12345", true)).contains("㔿十石"));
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

    /** Whole codes, issues 50 and 96, and characters in a row. Space and Enter wrote the same before issue 235. */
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
            {"scj", "vdo", "好人", null},
            {"scj", "jjnohegi", "輸入法", null},
            {"array", "lokjc", "我你", "我|kjc"},
            {"array", "kq.jfup", "使用者", null},
            {"dayi", "lga", "好人", "好|a"},
            {"dayi", "o1kxmg", "中文字", null},
            {"ez", "vbo", "好人", "好|o"},
            {"ez", "9d..7/", "陳承宏", null}, // Also exactly 200.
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

    /** The related table has 台灣 136838 and 臺灣 24053 times, so 台灣人 comes first. With 臺 the user still gets 臺灣人. */
    @Test(timeout = 60000)
    public void taiwanCanBeWrittenWithTheOtherCharacter() throws Exception {
        String input = "w96j0bp6";
        for (String word : new String[]{"臺", "灣", "人"}) {
            Mapping found = null;
            List<Mapping> list = type("phonetic", input, true);
            for (Mapping row : list.subList(0, Math.min(4, list.size()))) if (word.equals(row.getWord())) found = row;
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

    /** With 智慧組詞 off, three characters look like a number or a word. LIME writes the keys there, except in 注音. */
    @Test(timeout = 60000)
    public void threeCharactersWithoutPhrasesStayTyped() throws Exception {
        check(true, new String[][]{
                {"cj", "ojlkbqjka", null, "ojlkbqjka"},
                {"array", "kq.jfup", null, "kq.jfup"},
                {"dayi", "o1kxmg", null, "o1kxmg"},
                {"ez", "9d..7/", null, "9d..7/"},
                {"array10", "0361986754", null, "0361986754"},
        });
    }

    /** The guess asks for the rest of the input once, and the reading line does not search the input again. */
    @Test(timeout = 60000)
    public void guessCostsAtMostOneLookupPerKey() throws Exception {
        type("array10", "1234", false);
        // A new table loads the lists of a to z beside the input. That is no lookup for a key.
        Field prefetch = SearchServer.class.getDeclaredField("prefetchThread");
        prefetch.setAccessible(true);
        ((Thread) prefetch.get(null)).join();
        lookups.clear();
        assertTrue(server.getMappingByCode("12345", true, false).get(0).isDefaultChoice());
        server.keyToKeyname("12345");
        assertEquals(Arrays.asList("12345", "2345"), lookups);
    }

    /** A phrase that the user picked before is a row of the table. The related table does not know this one. */
    @Test(timeout = 60000)
    public void learnedPhraseStaysFirst() throws Exception {
        assertNull(db.isRelatedPhraseExist("㔿", "十石"));
        sql.execSQL("INSERT INTO choice_array10.array10(code,word,score) VALUES('12345','㔿十石',1)");
        try {
            check(true, new String[][]{{"array10", "12345", "㔿十石", "㔿十石"}});
        } finally {
            sql.execSQL("DELETE FROM choice_array10.array10 WHERE word='㔿十石'");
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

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
import android.database.Cursor;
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
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.zip.ZipInputStream;

/**
 * LD searches with the real 注音連打 dictionary (Database/phoneticcomplete.zip), which has thousands of
 * rows for one input. The small fixtures of the other tests cannot show what such a list pushes out.
 */
@RunWith(AndroidJUnit4.class)
public class LDQPDictionaryTest {
    private static LimeDB db;
    private static SQLiteDatabase sql;
    private static File file;
    private static File bundled;
    private static String savedKeyboard;
    private static String savedSimilar;
    private static SharedPreferences prefs;

    @BeforeClass
    public static void openDictionary() throws Exception {
        Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        file = new File(context.getCacheDir(), "ldqp-dictionary.db");
        unzipDictionary("phoneticcomplete.zip", file);
        prefs = PreferenceManager.getDefaultSharedPreferences(context);
        savedKeyboard = prefs.getString("phonetic_keyboard_type", null);
        savedSimilar = prefs.getString("similiar_list", null);
        assertTrue(prefs.edit().putString("phonetic_keyboard_type", "phonetic").putString("similiar_list", "20").commit());
        db = new LimeDB(context);
        sql = db.getWritableDatabase();
        sql.execSQL("ATTACH DATABASE '" + file.getPath() + "' AS dictionary");
        // Hides the installed table for this connection only.
        sql.execSQL("CREATE TEMP VIEW phonetic AS SELECT * FROM dictionary.phonetic");
        // The related table of LIME, not the one that this device has now.
        bundled = new File(context.getCacheDir(), "ldqp-lime.db");
        try (InputStream in = context.getResources().openRawResource(R.raw.lime); FileOutputStream out = new FileOutputStream(bundled)) {
            byte[] buffer = new byte[65536];
            for (int n; (n = in.read(buffer)) > 0; ) out.write(buffer, 0, n);
        }
        sql.execSQL("ATTACH DATABASE '" + bundled.getPath() + "' AS bundled");
        sql.execSQL("CREATE TEMP VIEW related AS SELECT * FROM bundled.related");
        db.setTableName("phonetic");
    }

    @AfterClass
    public static void closeDictionary() {
        sql.execSQL("DROP VIEW temp.phonetic");
        sql.execSQL("DETACH DATABASE dictionary");
        assertTrue(file.delete());
        sql.execSQL("DROP VIEW temp.related");
        sql.execSQL("DETACH DATABASE bundled");
        assertTrue(bundled.delete());
        assertTrue(prefs.edit().putString("phonetic_keyboard_type", savedKeyboard).putString("similiar_list", savedSimilar).commit());
    }

    static void unzipDictionary(String name, File target) throws Exception {
        try (InputStream asset = InstrumentationRegistry.getInstrumentation().getContext().getAssets().open(name);
             ZipInputStream zip = new ZipInputStream(asset); FileOutputStream out = new FileOutputStream(target)) {
            assertNotNull(zip.getNextEntry());
            byte[] buffer = new byte[65536];
            for (int n; (n = zip.read(buffer)) > 0; ) out.write(buffer, 0, n);
        }
    }

    /** One, two and three keys, with each tone and with none. */
    private static final String[][] SYLLABLES = {
            {"56", "植"}, {"53", "只"}, {"54", "至"}, {"y7", "子"}, {"5", "之"},
            {"su3", "你"}, {"j4", "物"}, {"cl3", "好"}, {"a86", "麻"}, {"2k7", "的"}, {"wu0", "天"}, {"5j", "豬"},
            {"su;6", "娘"}, {"vu;3", "想"}, {"5j;4", "狀"}, {"5j/", "中"}, {"xu.6", "流"},
    };

    /** Owner report 2: a complete first syllable keeps its character within reach, whatever follows. */
    @Test(timeout = 60000)
    public void frontCharacterStaysForEverySyllableShape() {
        List<String> missing = new ArrayList<>();
        for (String[] front : SYLLABLES) {
            for (String[] second : SYLLABLES) {
                // Without a tone key between them, some pairs are one syllable, such as 5 and j4.
                boolean toned = "3467".indexOf(front[0].charAt(front[0].length() - 1)) >= 0;
                String separator = toned ? "" : " ";
                for (int typed = 1; typed <= second[0].length(); typed++) {
                    String input = front[0] + separator + second[0].substring(0, typed);
                    check(front[1], input, front[0].length(), missing);
                }
            }
        }
        // The first syllable has no tone, the second one can have one.
        for (String input : new String[]{"suc", "sucl", "sucl3", "suc3", "sucl3a83", "suclwu0", "sua86"}) {
            check("你", input, 2, missing);
        }
        assertTrue(missing.size() + " inputs lost their front character: " + missing, missing.isEmpty());
    }

    private static void check(String word, String input, int keys, List<String> missing) {
        List<Mapping> rows = db.getMappingByCode(input, true, false);
        int place = 0;
        for (Mapping row : rows) {
            place++;
            if (!word.equals(row.getWord())) continue;
            int consumed = PhraseLearning.consumed(row.getCode(), input);
            if (consumed != keys) missing.add(input + " takes " + consumed + " keys for " + word);
            // Phrases keep their places, so the front can follow them, but it stays in the first list.
            if (place > 35) missing.add(input + " has " + word + " at " + place);
            return;
        }
        missing.add(input + " has no " + word);
    }

    /** Owner report 1: a phrase takes all keys of its characters with their tones, and no key of the next one. */
    @Test(timeout = 60000)
    public void phraseTakesExactlyItsTypedKeys() {
        Mapping phrase = null;
        List<Mapping> rows = db.getMappingByCode("56j4", true, true);
        for (Mapping row : rows) if ("植物".equals(row.getWord())) phrase = row;
        assertNotNull("植物 is not offered for 56j4", phrase);
        assertEquals("5j", phrase.getCode());
        Map<String, Set<String>> readings = readings();
        int checked = 0;
        List<String> wrong = new ArrayList<>();
        try (Cursor c = sql.rawQuery("SELECT word, code FROM phonetic WHERE length(word) = 2 AND _id % 7 = 0"
                + " UNION SELECT '植物', '5j'", null)) {
            while (c.moveToNext()) {
                String word = c.getString(0), code = c.getString(1);
                int middle = word.offsetByCodePoints(0, 1);
                for (String first : readings.getOrDefault(word.substring(0, middle), new HashSet<>())) {
                    for (String second : readings.getOrDefault(word.substring(middle), new HashSet<>())) {
                        if (!PhraseLearning.withoutTones(first + second).equals(code)) continue;
                        checked++;
                        for (String next : new String[]{"", "w", "wu0"}) {
                            String input = first + second + next;
                            int consumed = PhraseLearning.consumed(code, input);
                            if (consumed != input.length() - next.length()) wrong.add(word + " " + input + " takes " + consumed);
                        }
                    }
                }
            }
        }
        assertTrue("only " + checked + " phrases", checked > 2000);
        assertTrue(wrong.size() + " of " + checked + ": " + wrong.subList(0, Math.min(10, wrong.size())), wrong.isEmpty());
    }

    /** Owner decision: typed tones put matching phrases first, then the characters of the first syllable. */
    @Test(timeout = 60000)
    public void typedTonesDecideTheOrder() {
        expectFirst("56j4", "植物", "職務", "植", "職", "直");
        expectFirst("56j", "植物", "職務", "職位", "植", "職");
        expectFirst("56j4w", "植物", "職務", "植", "職", "直");
        // A phrase that matches every key comes first, then the shorter one.
        expectFirst("56j4m06", "植物園", "植物", "職務", "植", "職");
        expectFirst("su3cl3", "你好", "妳好", "你", "妳", "擬");
        // A tone on the second syllable only.
        expectFirst("sucl3", "你好", "妳好", "你", "妳");
        // A neutral tone is a way to speak, and the first tone can have a key.
        expectFirst("a8a87", "媽媽", "媽");
        expectFirst("rup wu0", "今天", "今");
        // 女 has two readings.
        expectFirst("sm3c96", "女孩");
        for (boolean all : new boolean[]{false, true}) {
            for (String input : new String[]{"56j", "56j4", "56j4w", "56j4m06"}) {
                List<Mapping> rows = db.getMappingByCode(input, true, all);
                List<String> words = words(rows);
                for (Mapping row : rows) {
                    if ("諸豬列主題主體".contains(row.getWord())) assertFalse(input + " " + row.getWord(), row.isExactMatchToCodeRecord());
                }
                for (String wrong : new String[]{"諸", "豬", "列", "主題", "主體"}) {
                    int place = words.indexOf(wrong);
                    if (place >= 0) assertTrue(input + ": " + wrong + " at " + place, place > words.indexOf("拓"));
                }
            }
        }
        // They stay reachable, and a pick takes the whole input.
        assertTrue(words(db.getMappingByCode("56j4", true, true)).contains("豬"));
        assertEquals(4, PhraseLearning.consumed("5j", "56j4"));
    }

    /**
     * Second review H1: the space that starts a pick keeps the list. As the first tone it still selects its characters.
     */
    @Test(timeout = 60000)
    public void spaceKeepsTheOrder() {
        for (String input : new String[]{"su3", "56", "a8a87", "vu;3", "56j4", "56j4w", "56j4m06", "su3cl3", "sucl3", "sm3c96", "suclwu0"}) {
            String typed = input + " ";
            for (boolean all : new boolean[]{false, true}) {
                List<Mapping> plain = db.getMappingByCode(input, true, all), spaced = db.getMappingByCode(typed, true, all);
                assertEquals(typed, words(plain), words(spaced));
                for (int i = 0; i < plain.size(); i++) {
                    assertEquals(typed + i, plain.get(i).isExactMatchToCodeRecord(), spaced.get(i).isExactMatchToCodeRecord());
                }
            }
        }
        expectFirst("56j4 ", "植物", "職務", "植", "職", "直");
        expectFirst("su3cl3 ", "你好", "妳好", "你", "妳", "擬");
        // No phrase has the first tone here, so the space only picks.
        expectFirst("sucl ", "你好", "妳好", "你", "妳", "呢");
        expectFirst("su3 ", "你", "妳");
        expectFirst("wu0 ", "天");
        expectFirst("rup wu0 ", "今天", "今");
        assertTrue(words(db.getMappingByCode("5j ", true, false)).subList(0, 5).contains("豬"));
        assertEquals("植 takes 56 of 56j4 and a space", 2, PhraseLearning.consumed("56", "56j4 "));
        assertFalse(PhraseLearning.hasRemainder("56j4 ", PhraseLearning.consumed("5j", "56j4 ")));
    }

    /** Third review: a space that is no first tone never changes the list, also when more keys follow. */
    @Test(timeout = 300000)
    public void spaceThatIsNoToneKeepsTheList() {
        for (String input : new String[]{
                // A: after a typed tone.
                "56 j4", "56 j4 ", "su3 cl3", "su3 cl3 ", "56j4 w", "56 j4 w", "sm3 c96",
                // B: one syllable that has no character with the first tone.
                "su ", "sm ", "gjo ", "bj ", "aj ",
                // C and D: an earlier syllable has no tone.
                "ej/ru ", "15 ", "2g ", "5g ", "1jwj/ ", "sucl ", "sucl w", "sucl wu0", "sucl wu0 "}) {
            for (boolean all : new boolean[]{false, true}) {
                assertEquals(input, words(db.getMappingByCode(input.replace(" ", ""), true, all)),
                        words(db.getMappingByCode(input, true, all)));
            }
        }
        expectFirst("56 j4", "植物", "職務", "植", "職", "直");
        expectFirst("su3 cl3", "你好", "妳好", "你", "妳", "擬");
        expectFirst("su ", "你");
        expectFirst("sm ", "女");
        expectFirst("ej/ru ", "攻擊");
        expectFirst("15 ", "標準");

        int checked = 0;
        List<String> wrong = new ArrayList<>();
        try (Cursor c = sql.rawQuery("SELECT DISTINCT code3r FROM phonetic WHERE length(word) = 2 AND _id % 10 = 0", null)) {
            while (c.moveToNext()) {
                String input = c.getString(0);
                if (input == null || input.matches("[1qaz2wsxedcrfv5tgbyhn]?[ujm]?[8ik,9ol.0p;/-]?")) continue;
                checked++;
                if (!words(db.getMappingByCode(input, true, false)).equals(words(db.getMappingByCode(input + " ", true, false)))) {
                    wrong.add(input);
                }
            }
        }
        assertTrue("only " + checked + " inputs", checked > 1000);
        assertTrue(wrong.size() + " of " + checked + ": " + wrong.subList(0, Math.min(10, wrong.size())), wrong.isEmpty());

        // The first tone still counts where every earlier syllable has its tone, and between two syllables.
        expectFirst("5 ", "之");
        expectFirst("wu0 ", "天");
        expectFirst("rup wu0 ", "今天", "今");
        expectFirst("5 ul4", "只要");
        assertNotEquals(words(db.getMappingByCode("rupwu0", true, false)), words(db.getMappingByCode("rup wu0 ", true, false)));
    }

    /** Fourth review: a space that is no first tone keeps the phrase that LIME builds with smart input. */
    @Test(timeout = 120000)
    public void spaceKeepsTheRuntimePhrase() throws Exception {
        withServer(server -> checkRuntimePhrases(server, "suclcl", "你好好", "ej/ru", "攻擊", "rup wu0", "今天", "su3cl3wu0", "你好天"));
        withStandardTable(server -> checkRuntimePhrases(server, "sucl", "你好", "eji6cj84", "國華", "1j4nj04", "不算", "su3cl3", "你好", "su3 cl3", "你好"));
    }

    /** Fifth review: a space that is a first tone belongs to its own character, also if fast typing skips its search. */
    @Test(timeout = 120000)
    public void firstToneBuildsTheRuntimePhrase() throws Exception {
        withStandardTable(server -> {
            for (String[] input : new String[][]{{"wk4fm ", "特區"}, {"u.6j ", "由於"}, {"w9 vu84", "台下"}, {"rup su06", "今年"}, {"rup wu0 ", "今天"}}) {
                List<Mapping> slow = typeKeys(server, input[0], "");
                assertEquals(input[0], input[1], slow.get(0).getWord());
                assertEquals(input[0] + " is highlighted", 1, highlighted(input[0], slow));
                assertEquals(input[0] + " is taken", input[0].length(), PhraseLearning.consumed(slow.get(0).getCode(), input[0]));
                server.initialCache();
                List<Mapping> fast = null;
                for (int end = 1; end <= input[0].length(); end++) {
                    if (end < input[0].length() && input[0].charAt(end - 1) == ' ') continue;
                    fast = server.getMappingByCode(input[0].substring(0, end), true, false);
                }
                assertEquals(input[0] + " typed fast", words(slow), words(fast.subList(1, fast.size())));
            }
            // A forgotten first tone, typed so fast after Backspace that only the last search runs.
            typeKeys(server, "tjg", "");
            assertEquals("tj g after tjg", "出是", typeKeys(server, "tj g", "tj ").get(0).getWord());
            assertEquals("space and Backspace", "特去", typeKeys(server, "wk4fm", "").get(0).getWord());
            typeKeys(server, "wk4fm ", "wk4fm");
            assertEquals("space and Backspace", "特去", typeKeys(server, "wk4fm", "wk4f").get(0).getWord());
        });
    }

    /** Owner decision: a phrase that the related table knows comes before a phrase of which it knows only the tail. */
    @Test(timeout = 120000)
    public void knownPhraseComesBeforeKnownTail() throws Exception {
        withStandardTable(server -> {
            for (String[] input : new String[][]{{"ej/ d9 n94", "公開賽"}, {"zo c;6mp6", "飛行員"}, {"ej/ ej/40 fm06", "公共安全"}}) {
                List<Mapping> rows = typeKeys(server, input[0], "");
                assertEquals(input[0], input[1], rows.get(0).getWord());
                assertEquals(input[0] + " is highlighted", 1, highlighted(input[0], rows));
            }
        });
    }

    /** Two characters of one code with the same score, first the one that is not in the common words. */
    private static final String[][] TIES = {{"yji4", "做", "作"}, {"fu4", "企", "氣"}, {"ap6", "門", "們"}, {"g4", "市", "是"}};

    /** Characters with the same score: the related table decides which one goes on with the phrase. */
    @Test(timeout = 120000)
    public void relatedTableDecidesBetweenEqualScores() throws Exception {
        withStandardTable(server -> {
            for (String[] tie : TIES) {
                sql.execSQL("DELETE FROM small.phonetic WHERE code = ? AND word IN (?, ?)", tie);
                for (int i = 1; i <= 2; i++) {
                    sql.execSQL("INSERT INTO small.phonetic (code, code3r, word, score, basescore) VALUES (?, ?, ?, 0, 200000)",
                            new Object[]{tie[0], PhraseLearning.withoutTones(tie[0]), tie[i]});
                }
            }
            for (String[] input : new String[][]{{"ej/ yji4", "工作"}, {"wu0 fu4", "天氣"}, {"ji3ap6", "我們"}, {"w8 ap6", "他們"},
                    {"204g4", "但是"}, {"ru.4g4", "就是"}, {"ej/yji", "工作"}, {"jiap", "我們"}, {"ej/ yji4ap6", "工作門"}}) {
                List<Mapping> rows = typeKeys(server, input[0], "");
                assertEquals(input[0], input[1], rows.get(0).getWord());
                assertEquals(input[0] + " is highlighted", 1, highlighted(input[0], rows));
            }
            for (String[] input : new String[][]{{"ej/ ap6", "工門"}, {"wu0 ap6", "天門"}, {"ej/ g4", "工市"}}) {
                assertEquals("no pair is known, " + input[0], input[1], typeKeys(server, input[0], "").get(0).getWord());
            }
            sql.execSQL("UPDATE small.phonetic SET score = 1 WHERE word = '做'");
            assertEquals("做 was picked", "工做", typeKeys(server, "ej/ yji4", "").get(0).getWord());
            sql.execSQL("UPDATE small.phonetic SET score = 1 WHERE word = '作'");
            assertEquals("both were picked", "工作", typeKeys(server, "ej/ yji4", "").get(0).getWord());
        });
    }

    /**
     * What the related table finds for an unfinished syllable says nothing about the finished one. After ㄍㄨㄥ ㄗㄨ it knows
     * 共組, but the next keys give 工做 again. So the result does not depend on the keys that were searched before.
     */
    @Test(timeout = 120000)
    public void tieDoesNotDependOnEarlierKeys() throws Exception {
        withStandardTable(server -> {
            sql.execSQL("UPDATE small.phonetic SET score = 1 WHERE word = '做'");
            // The syllables of each input. No pair is known, so the first character is the first one of the table.
            for (String[] input : new String[][]{{"ej/ ", "yji4", "工做"}, {"ej/ ", "rm4", "工據"}, {"u ", "m04", "一原"},
                    {"g/ ", "up ", "生因"}, {"g4", "ru04", "是間"}, {"g4", "g6", "是時"}}) {
                String keys = input[0] + input[1];
                assertEquals(keys + " key by key", input[2], typeKeys(server, keys, "").get(0).getWord());
                server.initialCache();
                server.getMappingByCode(input[0], true, false);
                assertEquals(keys + " syllable by syllable", input[2], server.getMappingByCode(keys, true, false).get(1).getWord());
                if (!input[0].endsWith(" ")) continue;
                server.initialCache();
                assertEquals(keys + " at once", input[2], server.getMappingByCode(keys, true, false).get(1).getWord());
            }
        });
    }

    /** A rare character has no score. The character of the full code comes before a built phrase: 㬈, not 昌月. */
    @Test
    public void characterWithoutScoreComesFirst() throws Exception {
        File file = new File(InstrumentationRegistry.getInstrumentation().getTargetContext().getCacheDir(), "ldqp-dictionary-cj.db");
        unzipDictionary("cj.zip", file);
        sql.execSQL("ATTACH DATABASE '" + file.getPath() + "' AS changjie");
        sql.execSQL("CREATE TEMP VIEW cj AS SELECT * FROM changjie.cj");
        try {
            withServer(server -> {
                server.setTableName("cj", false, false);
                assertEquals("㬈", typeKeys(server, "aabt", "").get(0).getWord());
            });
        } finally {
            db.setTableName("phonetic");
            sql.execSQL("DROP VIEW temp.cj");
            sql.execSQL("DETACH DATABASE changjie");
            assertTrue(file.delete());
        }
    }

    /** Of several tones in a row the last one counts, if the syllable has a character with it. */
    @Test(timeout = 300000)
    public void lastToneCounts() throws Exception {
        withServer(server -> checkLastTones(server, true));
        withStandardTable(server -> checkLastTones(server, false));
    }

    private static void checkLastTones(SearchServer server, boolean phrases) throws Exception {
        for (boolean smart : new boolean[]{true, false}) {
            assertTrue(prefs.edit().putBoolean("smart_chinese_input", smart).commit());
            for (String[] input : new String[][]{{"cl63", "cl3"}, {"cl33", "cl3"}, {"cl36", "cl6"}, {"cl 3", "cl3"}, {"cl63 ", "cl3 "},
                    {"2k37", "2k7"}, {"su3cl63", "su3cl3"}, {"su3cl33", "su3cl3"}, {"su63cl3", "su3cl3"}, {"su3cl63wu0", "su3cl3wu0"}}) {
                List<Mapping> once = typeKeys(server, input[1], ""), twice = typeKeys(server, input[0], "");
                assertEquals(input[0], words(once), words(twice));
                assertEquals(input[0] + " is highlighted", highlighted(input[1], once), highlighted(input[0], twice));
                for (int i = 0; i < once.size(); i++) {
                    if (once.get(i).isHasMoreRecordsMarkRecord()) continue;
                    // A pick takes the replaced tones too, and leaves the same keys.
                    assertEquals(input[0] + " after " + once.get(i).getWord(), rest(once.get(i), input[1]), db.lastTones(rest(twice.get(i), input[0])));
                }
            }
            assertEquals("好", typeKeys(server, "cl63", "").get(0).getWord());
            assertEquals("號", typeKeys(server, "cl36", "").get(0).getWord());
            assertEquals("的", typeKeys(server, "2k37", "").get(0).getWord());
            List<Mapping> hello = typeKeys(server, "su3cl63", "");
            assertEquals(smart || phrases ? "你好" : "你", hello.get(0).getWord());
            assertEquals(smart || phrases ? "" : "cl63", rest(hello.get(0), "su3cl63"));
            // Backspace brings the tone before it back.
            List<String> before = words(typeKeys(server, "cl6", ""));
            typeKeys(server, "cl63", "");
            assertEquals("cl63 and Backspace", before, words(typeKeys(server, "cl6", "cl")));
            // ㄋㄧ˙ has no character, so the list stays as it was before this rule.
            for (String input : new String[]{"su37", "su372k"}) {
                assertEquals(input, db.lastTones(input));
                List<Mapping> rows = typeKeys(server, input, "");
                int you = words(rows).indexOf("你");
                assertTrue(input + " has 你 at " + you, you >= 0 && you < 10);
                assertEquals(input, input.substring(3), rest(rows.get(you), input));
            }
        }
        try {
            // 倚天 41 has its own tone keys: 1 is ˙, 2 is ˊ, 3 is ˇ and 4 is ˋ.
            assertTrue(prefs.edit().putString("phonetic_keyboard_type", "eten").commit());
            List<String> once = words(typeKeys(server, "hz3", ""));
            assertEquals("好", once.get(0));
            assertEquals(once, words(typeKeys(server, "hz23", "")));
            // Here the key after a tone is a consonant, so every key counts.
            for (String[] layout : new String[][]{{"hsu", "hwfd"}, {"eten26", "hzfj"}}) {
                assertTrue(prefs.edit().putString("phonetic_keyboard_type", layout[0]).commit());
                server.initialCache();
                server.getMappingByCode(layout[1], true, false);
                assertEquals(layout[1], db.searchKeys(layout[1]));
                assertEquals("cl63", db.lastTones("cl63"));
            }
        } finally {
            assertTrue(prefs.edit().putString("phonetic_keyboard_type", "phonetic").commit());
            db.getMappingByCode("cl3", true, false);
        }
    }

    /** The typed keys that stay after a pick. */
    private static String rest(Mapping row, String input) {
        String code = row.getCode();
        if (row.isRuntimeBuiltPhraseRecord() && input.startsWith(code)) code = db.lastTones(code);
        return input.substring(PhraseLearning.consumed(code, input, db.lastTones(input)));
    }

    private interface ServerTest { void run(SearchServer server) throws Exception; }

    /** Database/phonetic.zip has no phrases. */
    private static void withStandardTable(ServerTest test) throws Exception {
        File small = new File(InstrumentationRegistry.getInstrumentation().getTargetContext().getCacheDir(), "ldqp-dictionary-small.db");
        unzipDictionary("phonetic.zip", small);
        sql.execSQL("ATTACH DATABASE '" + small.getPath() + "' AS small");
        sql.execSQL("DROP VIEW temp.phonetic");
        sql.execSQL("CREATE TEMP VIEW phonetic AS SELECT * FROM small.phonetic");
        try {
            withServer(test);
        } finally {
            sql.execSQL("DROP VIEW temp.phonetic");
            sql.execSQL("CREATE TEMP VIEW phonetic AS SELECT * FROM dictionary.phonetic");
            sql.execSQL("DETACH DATABASE small");
            assertTrue(small.delete());
        }
    }

    /** A search server with smart input on the table of this test. */
    private static void withServer(ServerTest test) throws Exception {
        Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        Field adapter = SearchServer.class.getDeclaredField("dbadapter");
        adapter.setAccessible(true);
        boolean smart = prefs.getBoolean("smart_chinese_input", true);
        assertTrue(prefs.edit().putBoolean("smart_chinese_input", true).commit());
        SearchServer server = new SearchServer(context);
        Object original = adapter.get(null);
        adapter.set(null, db);
        try {
            server.setTableName("cj", false, false);
            server.setTableName("phonetic", false, false);
            test.run(server);
        } finally {
            server.initialCache();
            adapter.set(null, original);
            assertTrue(prefs.edit().putBoolean("smart_chinese_input", smart).commit());
        }
    }

    private static void checkRuntimePhrases(SearchServer server, String... inputs) throws Exception {
        for (int i = 0; i < inputs.length; i += 2) {
            String input = inputs[i], phrase = inputs[i + 1];
            List<Mapping> rows = typeKeys(server, input, "");
            List<String> plain = words(rows);
            assertEquals(input, phrase, plain.get(0));
            assertEquals(input + " is highlighted", 1, highlighted(input, rows));
            rows = typeKeys(server, input + " ", input);
            assertEquals(input + " and a space", plain, words(rows));
            assertEquals(input + " and a space is highlighted", 1, highlighted(input + " ", rows));
            assertEquals(input + " after Backspace", plain, words(typeKeys(server, input, input.substring(0, input.length() - 1))));
            assertEquals(input + " after Backspace and a space", plain, words(typeKeys(server, input + " ", input)));
            List<String> next = words(typeKeys(server, input + "w", input));
            typeKeys(server, input + " ", "");
            assertEquals(input + ", a space and w", next, words(typeKeys(server, input + " w", input + " ")));
            // Fast typing skips the search for the input without the space.
            typeKeys(server, input.substring(0, input.length() - 1), "");
            List<Mapping> fast = server.getMappingByCode(input + " ", true, false);
            assertEquals(input + " and a fast space", plain, words(fast.subList(1, fast.size())));
            assertEquals(input + " and a fast space is highlighted", 1, LIMEService.defaultHighlightedCandidateIndex(fast, false));
            // The phrase takes its keys, and a key after them stays.
            String code = fast.get(1).getCode();
            assertFalse(input, PhraseLearning.hasRemainder(input + " ", PhraseLearning.consumed(code, input + " ")));
            assertEquals(input, "w", (input + " w").substring(PhraseLearning.consumed(code, input + " w")).trim());
        }
    }

    /** The place that a space or Enter picks, 0 for the typed keys. */
    private static int highlighted(String typed, List<Mapping> rows) {
        Mapping keys = new Mapping();
        keys.setWord(typed);
        keys.setCode(typed);
        keys.setComposingCodeRecord();
        List<Mapping> all = new ArrayList<>(rows);
        all.add(0, keys);
        return LIMEService.defaultHighlightedCandidateIndex(all, false);
    }

    /** The rows of the main query without the phrases or the characters of an extra query are no result to keep. */
    @Test(timeout = 60000)
    public void failedExtraLookupIsNotCached() throws Exception {
        withServer(server -> {
            server.initialCache();
            sql.execSQL("DROP VIEW temp.phonetic");
            // Reading the frequency of 你 fails. Only the query for the characters of the first syllable reads it.
            sql.execSQL("CREATE TEMP VIEW phonetic AS SELECT _id, code, code3r, word, score, CASE WHEN code = 'su3'"
                    + " THEN abs(-9223372036854775807 - 1) ELSE basescore END AS basescore FROM dictionary.phonetic");
            try {
                assertFalse(words(server.getMappingByCode("su3cl3", true, false)).contains("你"));
            } finally {
                sql.execSQL("DROP VIEW temp.phonetic");
                sql.execSQL("CREATE TEMP VIEW phonetic AS SELECT * FROM dictionary.phonetic");
            }
            List<String> rows = words(server.getMappingByCode("su3cl3", true, false));
            assertTrue("the failed search stayed in the cache: " + rows, rows.contains("你") && rows.contains("你好"));
        });
    }

    /** Searches as the keyboard does, for every key after {@code typed}. Returns the last list without the typed code. */
    private static List<Mapping> typeKeys(SearchServer server, String input, String typed) throws Exception {
        if (typed.isEmpty()) server.initialCache();
        List<Mapping> rows = null;
        for (int end = typed.length() + 1; end <= input.length(); end++) rows = server.getMappingByCode(input.substring(0, end), true, false);
        return rows.subList(1, rows.size());
    }

    /** Second review H2: a phrase takes every typed key, however many of its keys are still missing. */
    @Test(timeout = 120000)
    public void phraseTakesEveryPrefixOfItsKeys() {
        Map<String, Set<String>> readings = readings();
        int checked = 0;
        List<String> wrong = new ArrayList<>();
        try (Cursor c = sql.rawQuery("SELECT word, code FROM phonetic WHERE length(word) BETWEEN 2 AND 4 AND _id % 5 = 0"
                + " UNION SELECT word, code FROM phonetic WHERE word IN ('體育會','怎麼說','小說家')", null)) {
            while (c.moveToNext()) {
                String word = c.getString(0), code = c.getString(1);
                if (code == null) continue;
                for (String keys : spellings(word, code, readings)) {
                    for (int typed = 1; typed <= keys.length(); typed++) {
                        checked++;
                        String input = keys.substring(0, typed);
                        int consumed = PhraseLearning.consumed(code, input);
                        if (consumed != typed) wrong.add(word + " " + input + " takes " + consumed);
                    }
                }
            }
        }
        assertTrue("only " + checked + " inputs", checked > 20000);
        assertTrue(wrong.size() + " of " + checked + ": " + wrong.subList(0, Math.min(10, wrong.size())), wrong.isEmpty());
        for (String[] pick : new String[][]{{"wu3m4cj", "體育會"}, {"yk3a86m", "怎麼說"}, {"vul3m,4e", "小說家"}}) {
            Mapping phrase = null;
            for (Mapping row : db.getMappingByCode(pick[0], true, false)) if (pick[1].equals(row.getWord())) phrase = row;
            assertNotNull(pick[1] + " is not offered", phrase);
            assertEquals(pick[0], pick[0].length(), PhraseLearning.consumed(phrase.getCode(), pick[0]));
        }
    }

    private static Map<String, Set<String>> readings() {
        Map<String, Set<String>> readings = new HashMap<>();
        try (Cursor c = sql.rawQuery("SELECT word, code FROM phonetic WHERE length(word) = 1", null)) {
            while (c.moveToNext()) readings.computeIfAbsent(c.getString(0), key -> new HashSet<>()).add(c.getString(1));
        }
        return readings;
    }

    /** Every toned spelling of the phrase that has the keys of its row. */
    private static List<String> spellings(String word, String code, Map<String, Set<String>> readings) {
        List<String> found = new ArrayList<>(Arrays.asList(""));
        for (int i = 0, end; i < word.length(); i = end) {
            end = word.offsetByCodePoints(i, 1);
            List<String> longer = new ArrayList<>();
            for (String start : found) {
                for (String reading : readings.getOrDefault(word.substring(i, end), new HashSet<>())) {
                    if (reading != null && code.startsWith(PhraseLearning.withoutTones(start + reading))) longer.add(start + reading);
                }
            }
            found = longer;
        }
        found.removeIf(keys -> !PhraseLearning.withoutTones(keys).equals(code));
        return found;
    }

    /** Without a tone, no phrase moves. A learned phrase comes forward with its score. */
    @Test(timeout = 60000)
    public void tonelessInputAndScoresKeepTheirOrder() {
        List<String> plain = words(db.getMappingByCode("5j", true, true));
        assertEquals("主", plain.get(0));
        assertTrue("植物 at " + plain.indexOf("植物"), plain.indexOf("植物") > 0);
        expectFirst("sucl", "你好", "妳好", "你", "妳", "呢");
        // Quick codes with many phrases: three phrases, then characters of the first key.
        for (String input : new String[]{"5c", "5v", "gx", "yx"}) {
            List<Mapping> rows = db.getMappingByCode(input, true, false);
            int place = 0;
            while (place < rows.size() && rows.get(place).getWord().length() > 1) place++;
            assertTrue(input + " " + words(rows), place <= 3);
        }
        sql.execSQL("UPDATE dictionary.phonetic SET score = 5 WHERE word = '職務' AND code = '5j'");
        try {
            expectFirst("56j4", "職務", "植物", "職", "植");
        } finally {
            sql.execSQL("UPDATE dictionary.phonetic SET score = 0 WHERE word = '職務' AND code = '5j'");
        }
    }

    private static void expectFirst(String input, String... expected) {
        for (boolean all : new boolean[]{false, true}) {
            List<String> words = words(db.getMappingByCode(input, true, all));
            assertEquals(input, Arrays.asList(expected), words.subList(0, Math.min(expected.length, words.size())));
        }
    }

    private static List<String> words(List<Mapping> rows) {
        List<String> words = new ArrayList<>();
        for (Mapping row : rows) words.add(row.getWord());
        return words;
    }

    /** The separate search for the front must not slow down typing. The limit is generous for slow machines. */
    @Test(timeout = 60000)
    public void lookupsStayFast() {
        String[] inputs = {"5", "56", "56j", "56j4", "su3cl3", "suclwu0", "5j/sk6", "sc", "s", "5j", "cl63", "su3cl63"};
        long slowest = 0;
        String slow = "";
        for (String input : inputs) {
            db.getMappingByCode(input, true, false);
            long start = System.nanoTime();
            for (int i = 0; i < 5; i++) db.getMappingByCode(input, true, false);
            long time = (System.nanoTime() - start) / 5000;
            android.util.Log.i("LDQPDictionaryTest", input + " " + time + " us");
            if (time > slowest) {
                slowest = time;
                slow = input;
            }
        }
        assertTrue(slow + " takes " + slowest + " us", slowest < 100000);
    }
}

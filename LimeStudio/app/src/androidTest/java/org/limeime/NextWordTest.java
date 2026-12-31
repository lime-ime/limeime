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

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotEquals;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;

import android.content.Context;
import android.content.SharedPreferences;
import android.database.Cursor;
import org.sqlite.database.sqlite.SQLiteDatabase;
import android.preference.PreferenceManager;
import android.os.SystemClock;
import android.util.Log;
import android.view.inputmethod.EditorInfo;

import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.junit.After;
import org.junit.AfterClass;
import org.junit.Before;
import org.junit.BeforeClass;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.limeime.ui.controller.SetupImController;
import org.limeime.core.LimePairs;
import org.limeime.data.Mapping;
import org.limeime.data.Related;
import org.limeime.global.LIME;
import org.limeime.limedb.FirstStart;
import org.limeime.limedb.LimeDB;
import org.limeime.limedb.SuppliedDatabase;
import org.limeime.limedb.NextWords;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileInputStream;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;

/**
 * The words after a commit from lime-core. NextWordTest.swift has the same tests for iOS, with the same file of expected results. See
 * LIME7.md.
 */
@RunWith(AndroidJUnit4.class)
public class NextWordTest {
    private static File savedDatabase;

    private Context context;
    private LimeDB datasource;
    private SearchServer server;
    private SharedPreferences settings;
    private File model;

    @BeforeClass
    public static void saveDatabase() throws Exception {
        datasource(context()).whileClosed(live -> savedDatabase = LdSearchTest.saveLive(live));
    }

    @AfterClass
    public static void putDatabaseBack() throws Exception {
        LdSearchTest.putLiveBack(savedDatabase);
    }

    @Before
    public void setUp() throws Exception {
        assertEquals("the switch is on only in a build with the model", BuildConfig.LIME7, LimeDB.nextOfCore);
        context = context();
        datasource = datasource(context);
        settings = PreferenceManager.getDefaultSharedPreferences(context);
        settings.edit().remove("similiar_enable").remove("candidate_suggestion").commit();
        LdSearchTest.replaceLive(LdSearchTest.read(Lime6Seed.open()));
        try (SQLiteDatabase db = SQLiteDatabase.openDatabase(LdSearchTest.live().getPath(), null, SQLiteDatabase.OPEN_READWRITE)) {
            for (String[] row : cases("related")) {
                db.execSQL("DELETE FROM related WHERE pword=? AND cword=?", new Object[]{row[1], row[2]});
                db.execSQL("INSERT INTO related(pword,cword,score,basescore) VALUES(?,?,?,?)",
                        new Object[]{row[1], row[2], Integer.parseInt(row[3]), row[4].equals("-") ? null : Integer.parseInt(row[4])});
            }
            for (int i = 0; i < 20; i++) db.execSQL("INSERT INTO related(pword,cword,score,basescore) VALUES('ㄅ',?,?,0)", new Object[]{"字" + i, 100 - i});
        }
        model = new File(context.getCacheDir(), "next-word-model.db");
        assertTrue(!model.exists() || model.delete());
        makeModel(model);
        SuppliedDatabase.setForTesting(model);
        LimeDB.nextOfCore = FirstStart.enabled = true;
        assertTrue(DBServer.getInstance(context).runFirstStart());
        List<String> marks = new ArrayList<>();
        for (String[] row : cases("removed")) marks.add("INSERT INTO ngram(context,word,customorder) VALUES('@x','" + row[1] + "',-2)");
        datasource.whileClosed(live -> LdSearchTest.change(live, marks.toArray(new String[0])));
        server = new SearchServer(context);
    }

    @After
    public void tearDown() throws Exception {
        settings.edit().remove("similiar_enable").commit();
        datasource.whileClosed(live -> { }); // It closes the two files.
        SuppliedDatabase.setForTesting(null);
        LimeDB.nextOfCore = FirstStart.enabled = BuildConfig.LIME7;
        assertTrue(model.delete());
    }

    /** The learned pairs come first, then the own ones, then the model. Removed phrases and supplied pairs do not come. */
    @Test(timeout = 60000)
    public void theWordsAreTheExpectedOnes() throws Exception {
        List<String[]> cases = cases("words");
        assertEquals(9, cases.size());
        for (String[] fields : cases) {
            assertEquals(fields[1], fields[4], text(server.getRelatedByWord(fields[3], fields[2], false)));
            assertEquals(fields[1], fields[4], text(server.getRelatedByWord(fields[3], fields[2], true)));
        }
        Mapping first = server.getRelatedByWord("中華", "大中華", false).get(0);
        assertTrue(first.isRelatedPhraseRecord());
        assertEquals("大中華", first.getPword());
        assertEquals("", first.getCode());
    }

    @Test(timeout = 60000)
    public void theTextBeforeTheCursorIsTheOriginalOne() throws Exception {
        List<String[]> cases = cases("before");
        assertEquals(7, cases.size());
        for (String[] fields : cases) {
            List<NextWords.Commit> commits = new ArrayList<>();
            for (String commit : fields[4].split(" ")) commits.add(new NextWords.Commit(commit.split(">")[0], commit.split(">")[1]));
            assertEquals(fields[1], fields[5], NextWords.textBefore(fields[3].equals("-") ? "" : fields[3], commits, fields[2].equals("1")));
        }
        assertEquals("no text at all", "中華", NextWords.textBefore(null, Collections.singletonList(new NextWords.Commit("中華", "中華")), false));
    }

    @Test(timeout = 60000)
    public void aPasswordFieldAndTheOptionGiveNothing() throws Exception {
        int text = EditorInfo.TYPE_CLASS_TEXT, number = EditorInfo.TYPE_CLASS_NUMBER;
        for (int type : new int[]{text | EditorInfo.TYPE_TEXT_VARIATION_PASSWORD, text | EditorInfo.TYPE_TEXT_VARIATION_WEB_PASSWORD,
                text | EditorInfo.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD | EditorInfo.TYPE_TEXT_FLAG_NO_SUGGESTIONS, number | EditorInfo.TYPE_NUMBER_VARIATION_PASSWORD}) {
            assertTrue(Integer.toHexString(type), LIMEService.isPasswordField(field(type)));
        }
        // The numbers of the variations have another meaning in another class.
        for (int type : new int[]{0, text, text | EditorInfo.TYPE_TEXT_VARIATION_URI, number, number | EditorInfo.TYPE_TEXT_VARIATION_PASSWORD}) {
            assertFalse(Integer.toHexString(type), LIMEService.isPasswordField(field(type)));
        }
        assertFalse(LIMEService.isPasswordField(null));
        assertTrue("a password", LIMEService.isPrivateField(field(text | EditorInfo.TYPE_TEXT_VARIATION_PASSWORD)));
        assertFalse(LIMEService.isPrivateField(field(text)));
        assertFalse(LIMEService.isPrivateField(null));
        EditorInfo secret = field(text);
        secret.imeOptions = EditorInfo.IME_ACTION_SEARCH | EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING;
        assertTrue("a private window", LIMEService.isPrivateField(secret));

        settings.edit().putBoolean("similiar_enable", false).commit();
        assertEquals("-", text(server.getRelatedByWord("中華", "中華", true)));
    }

    /** 匯入預設字庫 brings back the supplied pairs that the user deleted, and nothing else. It holds after the next first start. */
    @Test(timeout = 60000)
    public void theDefaultRelatedWordsBringDeletedSuppliedPairsBack() throws Exception {
        assertTrue("a pair of the user only", datasource.removePair("中華", "料理"));
        assertEquals(1, datasource.addOrUpdateRelatedPhraseRecord("中華", "小吃"));
        String before = text(server.getRelatedByWord("中華", "中華", true));
        assertTrue("a pair of the model", datasource.removePair("中華", "民國"));
        assertNotEquals(before, text(server.getRelatedByWord("中華", "中華", true)));
        List<String> rows = new ArrayList<>();
        datasource.whileClosed(live -> rows.add(column(live, "SELECT count(*) FROM related")));

        assertTrue(new SetupImController(context, DBServer.getInstance(context), server).importDbDefaultRelated());
        assertEquals(before, text(server.getRelatedByWord("中華", "中華", true)));
        datasource.whileClosed(live -> assertEquals("nothing is doubled", rows.get(0), column(live, "SELECT count(*) FROM related")));
        for (LimePairs.Pair pair : LimePairs.list(LdSearchTest.live())) {
            assertFalse("not a pair of the user: " + pair, pair.first.equals("中華") && pair.second.equals("民國"));
        }

        datasource.whileClosed(live -> LdSearchTest.change(live, LdSearchTest.FORGET_FIRST_START));
        assertTrue(DBServer.getInstance(context).runFirstStart());
        assertEquals(before, text(server.getRelatedByWord("中華", "中華", true)));
    }

    /** After an update from LIME 6, no supplied row may look like a pair of the user. */
    @Test(timeout = 60000)
    public void theSuppliedPairsAreKnown() {
        // The first and the last rows of the table of LIME 6
        for (String[] pair : new String[][]{{"我", "們", "16"}, {"我", "家", "14"}, {"我", "有話要說", "11"}, {"我", "行我素", "10"}, {"臠", "割", "1"}}) {
            assertTrue(pair[0] + pair[1], NextWords.Supplied.has(context, pair[0], pair[1], Integer.parseInt(pair[2])));
        }
        assertTrue("the number of an earlier release", NextWords.Supplied.has(context, "電", "信", 233));
        assertFalse("another number", NextWords.Supplied.has(context, "電", "信", 234));
    }

    /** A pick counts in the pairs of lime-core, and the next list has it. The table of LIME 6 does not change any more. */
    @Test(timeout = 60000)
    public void aLearnedPairIsThereAtOnce() throws Exception {
        assertEquals("料理 隊 飯店", start("中華", 3));
        for (int i = 1; i <= 3; i++) assertEquals(i, datasource.addOrUpdateRelatedPhraseRecord("中華", "小吃"));
        assertEquals("料理 小吃 隊 飯店", start("中華", 4));
        datasource.whileClosed(live -> assertEquals("0", column(live, "SELECT count(*) FROM related WHERE cword='小吃'")));
    }

    /** What the user made in LIME 6 without a score, and with a number of LIME for another pair */
    @Test(timeout = 60000)
    public void thePairsOfLime6NeedNoRowOfTheOldTable() throws Exception {
        assertEquals("燈泡", start("電", 1));
        datasource.whileClosed(live -> LdSearchTest.change(live, "DELETE FROM related"));
        assertEquals("料理 隊 飯店 一番 電信 民國 山 人", text(server.getRelatedByWord("中華", "中華", true)));
        assertEquals("燈泡", start("電", 1));
    }

    @Test(timeout = 60000)
    public void aLongListHasTheMarkForMore() throws Exception {
        List<Mapping> some = server.getRelatedByWord("ㄅ", "ㄅ", false), all = server.getRelatedByWord("ㄅ", "ㄅ", true);
        assertEquals(16, some.size());
        assertTrue(some.get(15).isHasMoreRecordsMarkRecord());
        assertEquals(20, all.size());
        assertEquals("字0", all.get(0).getWord());
        assertEquals(text(all.subList(0, 15)), text(some.subList(0, 15)));
    }

    /** Without the switch and before the first start, the list is the one of LIME 6. */
    @Test(timeout = 60000)
    public void otherwiseTheListIsTheOneOfTheTable() throws Exception {
        String table = text(server.getRelatedByWord("中華", false));
        assertNotEquals(table, text(server.getRelatedByWord("中華", "中華", false)));
        LimeDB.nextOfCore = false;
        assertEquals("the switch is off", table, text(server.getRelatedByWord("中華", "中華", false)));
        LimeDB.nextOfCore = true;
        datasource.whileClosed(live -> LdSearchTest.change(live, LdSearchTest.FORGET_FIRST_START));
        assertEquals("the first start is necessary", table, text(server.getRelatedByWord("中華", "中華", false)));
        assertTrue(DBServer.getInstance(context).runFirstStart());
        assertNotEquals(table, text(server.getRelatedByWord("中華", "中華", false)));
    }

    /** The files are closed for the copy, and the next call opens them again. */
    @Test(timeout = 60000)
    public void aReplacedDatabaseIsReadAgain() throws Exception {
        assertEquals("料理 隊 飯店", start("中華", 3));
        datasource.whileClosed(live -> {
            LdSearchTest.change(live, "UPDATE ngram SET userscore=9 WHERE context='中華' AND word='飯店'");
            assertNull("nobody may open the files now", datasource.nextWords("中華", "中華", false));
        });
        assertEquals("飯店 料理 隊", start("中華", 3));
    }

    /** The model still has the word, and the user learned the pair. */
    @Test(timeout = 60000)
    public void aDeletedPairStaysAwayUntilTheUserWantsItAgain() throws Exception {
        assertTrue(datasource.removePair("中華", "民國"));
        assertTrue(datasource.removePair("中華", "料理"));
        String without = "隊 飯店 一番 電信 山 人";
        assertEquals(without, start("中華", 6));
        assertEquals("a longer text", "電視網 " + without, text(server.getRelatedByWord("中華", "大中華", true)));
        datasource.whileClosed(live -> {
            assertEquals("", column(live, "SELECT name FROM sqlite_master WHERE name='related_removed'"));
            // 連打 uses the marks and the rows of this table.
            assertEquals("影院 電話", column(live, "SELECT word FROM ngram WHERE customorder=-2 ORDER BY word"));
            assertEquals("4", column(live, "SELECT userscore FROM ngram WHERE context='中華' AND word='料理'"));
            LdSearchTest.change(live, LdSearchTest.FORGET_FIRST_START); // as after a restore
        });
        assertTrue(DBServer.getInstance(context).runFirstStart());
        assertEquals(without, text(server.getRelatedByWord("中華", "中華", true)));

        assertTrue(datasource.addPair("中華", "民國"));
        assertEquals("added on the page", "隊 飯店 民國 一番 電信 山 人", text(server.getRelatedByWord("中華", "中華", true)));
        assertEquals("a use has no effect", 4, datasource.addOrUpdateRelatedPhraseRecord("中華", "料理"));
        assertEquals("隊 飯店 民國 一番 電信 山 人", text(server.getRelatedByWord("中華", "中華", true)));
        assertTrue(datasource.addPair("中華", "料理"));
        assertEquals("with its uses from before", "料理 隊 飯店 民國 一番 電信 山 人", text(server.getRelatedByWord("中華", "中華", true)));

        List<String> page = new ArrayList<>();
        for (Related one : server.searchRelatedForManagement("中華", 2, 1)) page.add(one.getPword() + one.getCword() + one.getUserscore());
        assertEquals("the second page starts after the first pair", Arrays.asList("中華隊2", "中華飯店1"), page);
        assertEquals(5, server.countRelatedForManagement("中華"));
        assertFalse(server.addPair("中華", ""));
    }

    /** 腦 after 電 is the word 電腦, and no word that follows. The rule is the one of uses::picked in lime-core. */
    @Test(timeout = 60000)
    public void thePickOfAnEndingCountsTheCompleteWord() throws Exception {
        Mapping ending = null, following = null;
        for (Mapping one : server.getRelatedByWord("電", "電", true)) {
            if (one.getWord().equals("腦")) ending = one;
            if (one.getWord().equals("的")) following = one;
        }
        assertTrue(ending.isEnding());
        assertFalse(following.isEnding());
        server.commit(ending, false, false, () -> { });
        waitForUses("", "電腦", "1");
        server.commit(ending, false, true, () -> { }); // It only confirms the order.
        server.commit(following, false, false, () -> { });
        server.commit(ending, false, false, () -> { });
        waitForUses("", "電腦", "2");
        assertEquals("", uses("", "電的"));
        assertEquals("", uses("電", "腦"));

        // The end of the input makes the pairs: 電 + 的 is one, and 電 + 腦 is none.
        Mapping first = new Mapping();
        first.setWord("電");
        first.setCode("2u04");
        first.setExactMatchToCodeRecord();
        for (Mapping second : new Mapping[]{ending, following}) {
            server.learnRelatedPhraseAndUpdateScore(first);
            server.learnRelatedPhraseAndUpdateScore(second);
            server.postFinishInput();
        }
        waitForUses("電", "的", "1");
        assertEquals("", uses("電", "腦"));
    }

    private static String uses(String context, String word) {
        return column(LdSearchTest.live(), "SELECT userscore FROM ngram WHERE userscore>0 AND context='" + context + "' AND word='" + word + "'");
    }

    private static void waitForUses(String context, String word, String uses) {
        for (int i = 0; i < 200 && !uses(context, word).equals(uses); i++) SystemClock.sleep(50);
        assertEquals(uses, uses(context, word));
    }

    /** The page corrects a pair: its uses go to the new one, and the old one is deleted. */
    @Test(timeout = 60000)
    public void aCorrectedPairKeepsItsUses() throws Exception {
        List<Related> page = server.searchRelatedForManagement("中華", 1, 0);
        assertEquals("料理4", page.get(0).getCword() + page.get(0).getUserscore());
        new org.limeime.ui.controller.ManageImController(server).updateRelatedPhrase(page.get(0), "中華", "料里");
        page = server.searchRelatedForManagement("中華", 1, 0);
        assertEquals("料里4", page.get(0).getCword() + page.get(0).getUserscore());
        assertEquals("料里", start("中華", 1));
        assertFalse(Arrays.asList(text(server.getRelatedByWord("中華", "中華", true)).split(" ")).contains("料理"));
    }

    /** The button that empties the list blocks nothing: LIME can learn the pairs again. A pair that the user deleted before stays away. */
    @Test(timeout = 60000)
    public void anEmptiedListCanBeLearnedAgain() throws Exception {
        assertTrue(datasource.removePair("中華", "隊"));
        assertTrue(server.countRelatedForManagement("中華") > 0);
        datasource.clearTable(LIME.DB_TABLE_RELATED);
        assertEquals(0, server.countRelatedForManagement("中華"));
        List<Mapping> list = server.getRelatedByWord("中華", "中華", true);
        assertFalse(list.isEmpty());
        for (Mapping one : list) assertFalse(one.getWord(), LimeDB.isRemovable(one));
        assertTrue("a pair of the model", text(list).contains("民國"));
        assertEquals(1, datasource.addOrUpdateRelatedPhraseRecord("中華", "飯店"));
        assertEquals("飯店", start("中華", 1));
        datasource.addOrUpdateRelatedPhraseRecord("中華", "隊");
        assertFalse(Arrays.asList(text(server.getRelatedByWord("中華", "中華", true)).split(" ")).contains("隊"));
    }

    /** × on a related word, in the keyboard: for a learned or added pair, and for no supplied one, also after the user picked it. */
    @Test(timeout = 60000)
    public void theKeyboardRemovesOnlyAPairOfTheUser() throws Exception {
        // 電信 is a pair of the model, and the user picked it.
        assertEquals(1, datasource.addOrUpdateRelatedPhraseRecord("中華", "電信"));
        // 客運 is a learned pair that the model does not have.
        assertEquals(1, datasource.addOrUpdateRelatedPhraseRecord("中華", "客運"));
        List<Mapping> list = server.getRelatedByWord("中華", "中華", true);
        Mapping supplied = word(list, "電信"), learned = word(list, "客運"), added = word(list, "一番");
        assertTrue("the user used it", supplied.isOfUser());
        assertFalse(server.canRemove(supplied));
        assertFalse(server.removeLearned(supplied));
        assertFalse("never picked", server.canRemove(word(list, "民國")));
        assertTrue(server.canRemove(learned));
        assertTrue(server.removeLearned(learned));
        assertTrue(server.removeLearned(added));
        List<String> left = Arrays.asList(text(server.getRelatedByWord("中華", "中華", true)).split(" "));
        assertTrue(left.contains("電信"));
        assertFalse(left.contains("客運"));
        assertFalse(left.contains("一番"));
    }

    private static Mapping word(List<Mapping> list, String word) {
        for (Mapping one : list) if (one.getWord().equals(word)) return one;
        throw new AssertionError(word);
    }

    /** A learned pair with a longer first word stays. */
    @Test(timeout = 60000)
    public void aDeletedPairHidesNoLongerPairOfTheUser() throws Exception {
        assertEquals(1, datasource.addOrUpdateRelatedPhraseRecord("大中華", "民國"));
        assertTrue(datasource.removePair("中華", "民國"));
        assertEquals("料理 隊 飯店 一番 電信 山 人", text(server.getRelatedByWord("中華", "中華", true)));
        assertTrue(Arrays.asList(text(server.getRelatedByWord("中華", "大中華", true)).split(" ")).contains("民國"));
    }

    /** Only for the log. The user waits for this after each commit. The time with the real model is what counts. */
    @Test(timeout = 60000)
    public void oneCallWritesItsTimeIntoTheLog() throws Exception {
        for (String text : new String[]{"中華", "一二三四五六中華"}) {
            long[] times = new long[100];
            for (int i = 0; i < times.length; i++) {
                long start = System.nanoTime();
                assertFalse(server.getRelatedByWord("中華", text, true).isEmpty());
                times[i] = System.nanoTime() - start;
            }
            double first = times[0] / 1e6;
            Arrays.sort(times);
            Log.i("NextWordTime", text.length() + " characters: first " + first + " ms, middle " + times[50] / 1e6 + " ms, slowest " + times[99] / 1e6 + " ms");
        }
    }

    // Helpers

    private static Context context() {
        return InstrumentationRegistry.getInstrumentation().getTargetContext();
    }

    private static LimeDB datasource(Context context) {
        return DBServer.getInstance(context).datasource;
    }

    private static String column(File file, String query) {
        StringBuilder text = new StringBuilder();
        try (SQLiteDatabase db = SQLiteDatabase.openDatabase(file.getPath(), null, SQLiteDatabase.OPEN_READONLY); Cursor row = db.rawQuery(query, null)) {
            while (row.moveToNext()) text.append(text.length() == 0 ? "" : " ").append(row.getString(0));
        }
        return text.toString();
    }

    private static EditorInfo field(int inputType) {
        EditorInfo field = new EditorInfo();
        field.inputType = inputType;
        return field;
    }

    /** The first words after a commit */
    private String start(String word, int count) throws Exception {
        return text(server.getRelatedByWord(word, word, false).subList(0, count));
    }

    private static String text(List<Mapping> list) {
        StringBuilder text = new StringBuilder();
        for (Mapping one : list) text.append(text.length() == 0 ? "" : " ").append(one.getWord());
        return text.length() == 0 ? "-" : text.toString();
    }

    private static List<String[]> cases(String kind) throws Exception {
        List<String[]> cases = new ArrayList<>();
        try (BufferedReader reader = new BufferedReader(new InputStreamReader(InstrumentationRegistry.getInstrumentation().getContext().getAssets()
                .open("next_word_cases.txt"), StandardCharsets.UTF_8))) {
            for (String line; (line = reader.readLine()) != null; ) if (line.startsWith(kind + "\t")) cases.add(line.split("\t"));
        }
        assertFalse(kind, cases.isEmpty());
        return cases;
    }

    /** As the real one: a complete file without a WAL, because lime-core opens it as a file that nobody changes. */
    private static void makeModel(File file) throws Exception {
        List<String[]> rows = cases("model");
        try (SQLiteDatabase db = SQLiteDatabase.openOrCreateDatabase(file, null)) {
            db.disableWriteAheadLogging();
            db.rawQuery("PRAGMA journal_mode=DELETE", null).close();
            db.execSQL("CREATE TABLE ngram(context TEXT NOT NULL,word TEXT NOT NULL,basescore REAL,userscore INTEGER NOT NULL DEFAULT 0,"
                    + "customorder INTEGER,PRIMARY KEY(context,word)) WITHOUT ROWID");
            db.execSQL("CREATE INDEX imported ON ngram(customorder) WHERE customorder IS NOT NULL");
            db.execSQL("CREATE TABLE metadata(key TEXT PRIMARY KEY,value TEXT)");
            db.execSQL("INSERT INTO metadata VALUES('model','3'),('ngram_schema','3'),('ngram_data','1')");
            for (String[] row : rows) {
                db.execSQL("INSERT INTO ngram(context,word,basescore) VALUES(?,?,?)",
                        new Object[]{row[1].equals("-") ? "" : row[1], row[2], Double.parseDouble(row[3])});
            }
            db.setVersion(3);
        }
    }
}

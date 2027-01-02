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
import android.os.Debug;
import android.os.SystemClock;
import android.util.Log;

import androidx.preference.PreferenceManager;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.junit.After;
import org.junit.AfterClass;
import org.junit.Before;
import org.junit.BeforeClass;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.limeime.core.LimeCore;
import org.limeime.core.LimeLd;
import org.limeime.core.LimeLearn;
import org.limeime.core.LimePhrases;
import org.limeime.data.Mapping;
import org.limeime.global.LIME;
import org.limeime.limedb.FirstStart;
import org.limeime.limedb.LdSearch;
import org.limeime.limedb.LimeDB;
import org.limeime.limedb.SuppliedDatabase;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.concurrent.atomic.AtomicReference;

/**
 * The 連打 search of LIME 7: the rows for lime-core, and what the keyboard gets. The table, the model and the learned words are
 * made up. LdSearchTest.swift has the same tests for iOS. See LIME7.md.
 */
@RunWith(AndroidJUnit4.class)
public class LdSearchTest {
    private static File savedDatabase;

    private Context context;
    private LimeDB datasource;
    private SharedPreferences settings;
    private File model;

    @BeforeClass
    public static void saveDatabase() throws Exception {
        DBServer.getInstance(context()).datasource.whileClosed(live -> savedDatabase = saveLive(live));
    }

    @AfterClass
    public static void putDatabaseBack() throws Exception {
        putLiveBack(savedDatabase);
    }

    @Before
    public void setUp() throws Exception {
        assertEquals("the switch is on only in a build with the model", BuildConfig.LIME7, FirstStart.enabled);
        assertTrue("快拼 is on in the normal build", LdSearch.quick);
        context = context();
        DBServer server = DBServer.getInstance(context);
        datasource = server.datasource;
        settings = PreferenceManager.getDefaultSharedPreferences(context);
        settings.edit().remove("phonetic_keyboard_type").remove("physical_keyboard_type").remove("learning_switch").commit();
        replaceLive(read(Lime6Seed.open()));
        try (SQLiteDatabase db = SQLiteDatabase.openDatabase(live().getPath(), null, SQLiteDatabase.OPEN_READWRITE)) {
            fill(db);
        }
        model = new File(context.getCacheDir(), "ld-model-made-up.db");
        assertTrue(!model.exists() || model.delete());
        makeModel(model);
        SuppliedDatabase.setForTesting(model);
        FirstStart.enabled = true;
        assertTrue(server.runFirstStart());
        datasource.setTableName(LIME.DB_TABLE_PHONETIC);
    }

    @After
    public void tearDown() throws Exception {
        LdSearch.quick = true;
        settings.edit().remove("phonetic_keyboard_type").remove("physical_keyboard_type").remove("learning_switch").commit();
        datasource.whileClosed(live -> { }); // It closes the session.
        SuppliedDatabase.setForTesting(null);
        FirstStart.enabled = BuildConfig.LIME7;
        assertTrue(model.delete());
    }

    private static LdSearch.Options options(boolean sort) {
        return new LdSearch.Options(LIME.DB_TABLE_PHONETIC, LimeLd.KEYS_STANDARD, true, sort, true);
    }

    // The border to lime-core

    @Test(timeout = 60000)
    public void lime_coreReadsTheTableItself() throws Exception {
        LimeLd.Failure unknown = assertThrows(LimeLd.Failure.class, () -> session(live(), "related", false));
        assertEquals(LimeCore.ARGUMENT, unknown.code);
        LimeLd session = session(live(), LIME.DB_TABLE_PHONETIC, false);
        try {
            assertEquals("你", session.search("su3").get(0).text);
            datasource.addRecord("phonetic", row("su3", "su", " ")); // no word
            datasource.addRecord("phonetic", row("su3", "su", "擬"));
            List<String> all = texts(session.search("su3"));
            assertTrue("without a word from LIME", all.contains("擬"));
            assertFalse(all.contains(" "));
            session.limit(2);
            assertEquals(all.subList(0, 2), texts(session.search("su3")));
            session.limit(0);
            assertEquals(all, texts(session.search("su3")));
        } finally {
            session.close();
        }
        assertNull(session.search("su"));
        session.close();
    }

    private static LimeLd session(File file, String table, boolean quick) throws LimeLd.Failure {
        return new LimeLd(file, table, LimeLd.KEYS_STANDARD, true, quick, true, true);
    }

    private static List<String> texts(List<LimeLd.Found> list) {
        List<String> texts = new ArrayList<>();
        for (LimeLd.Found found : list) texts.add(found.text);
        return texts;
    }

    /** The list comes inside the search, its result can be picked at once, and a look at the changes keeps the keys. */
    @Test(timeout = 60000)
    public void theListComesBeforeTheEndOfTheSearch() throws Exception {
        LimeLd session = session(live(), "phonetic", false);
        try {
            session.type("su3cl3");
            session.lookAgain();
            List<String> seen = new ArrayList<>();
            session.results(list -> {
                seen.addAll(texts(list));
                long action = session.pick(list.get(0));
                assertTrue(action != 0);
                session.confirm(action, true);
            });
            assertEquals("你好", seen.get(0));
        } finally {
            session.close();
        }
        session.lookAgain();
        session.results(list -> fail("after the close"));
    }

    /** As LIME 6: a short list for each key, and the long one when the user wants to see more. Both start with the same words. */
    @Test(timeout = 60000)
    public void eachKeyGivesAShortList() throws Exception {
        datasource.whileClosed(live -> {
            List<String> rows = new ArrayList<>();
            for (int i = 0; i < 300; i++) rows.add("INSERT INTO phonetic(code,code3r,word,score,basescore) VALUES('ru2','ru','" + (char) (0x5000 + i) + "',0,1)");
            change(live, rows.toArray(new String[0]));
        });
        SearchServer server = phonetic();
        List<Mapping> some = server.getMappingByCode("ru2", true, false), more = server.getMappingByCode("ru2", true, true),
                all = server.getMappingByCode("ru2", true, true);
        assertEquals("the keys, the words and the mark", LimeDB.SHORT_LIST + 2, some.size());
        assertTrue(some.get(some.size() - 1).isHasMoreRecordsMarkRecord());
        assertEquals(LimeDB.LONG_LIST + 2, more.size());
        assertTrue(more.get(more.size() - 1).isHasMoreRecordsMarkRecord());
        assertEquals("the keys, the 300 rows and 𠮷", 302, all.size());
        assertEquals(words(all).subList(0, LimeDB.LONG_LIST + 1), words(more).subList(0, LimeDB.LONG_LIST + 1));
        for (Mapping one : all) assertFalse(one.isHasMoreRecordsMarkRecord());
        assertEquals(words(all).subList(0, LimeDB.SHORT_LIST + 1), words(some).subList(0, LimeDB.SHORT_LIST + 1));
        assertFalse("a list that is complete", server.getMappingByCode("su3", true, false).stream().anyMatch(Mapping::isHasMoreRecordsMarkRecord));
    }

    // The keyboard

    @Test(timeout = 60000)
    public void theKeyboardGetsPhrasesAndCharacters() throws Exception {
        for (String[] keyboard : new String[][]{{"phonetic", "sucl"}, {"eten", "nehz"}}) {
            settings.edit().putString("phonetic_keyboard_type", keyboard[0]).commit();
            List<Mapping> list = search(keyboard[1]);
            assertNotNull(keyboard[0], list);
            assertEquals(keyboard[0], "你好", list.get(0).getWord());
            assertTrue(list.get(0).isExactMatchToCodeRecord());
            assertEquals("the keys of the table", "sucl", list.get(0).getCode());
            Mapping front = find(list, "你");
            assertNotNull(keyboard[0], front);
            assertTrue(front.isPartialMatchToCodeRecord());
            assertEquals("su", front.getCode());
        }
        settings.edit().remove("phonetic_keyboard_type").commit();
        SearchServer server = new SearchServer(context);
        server.setTableName(LIME.DB_TABLE_PHONETIC, true, true);
        List<Mapping> all = server.getMappingByCode("sucl", true, false);
        assertTrue(all.get(0).isComposingCodeRecord());
        assertEquals("你好", all.get(1).getWord());
        assertEquals("a pick of 你 leaves cl", 2, server.getRealCodeLength(find(all, "你"), "sucl"));
        assertEquals(4, server.getRealCodeLength(all.get(1), "sucl"));
    }

    /** A new installation with the real model: a word of three characters is in 連打, and its rest is a next word of the first character. */
    @Test(timeout = 180000)
    public void theSuppliedModelHasAWordOfThreeCharacters() throws Exception {
        assumeTrue("a build without the model", BuildConfig.LIME7);
        SuppliedDatabase.setForTesting(null);
        replaceLive(null);
        assertTrue(DBServer.getInstance(context).runFirstStart());
        datasource.setTableName(LIME.DB_TABLE_PHONETIC);
        assertEquals("the model has the word", Arrays.asList("金項鍊"),
                live("SELECT word FROM ngram WHERE context='' AND word='金項鍊' AND basescore IS NOT NULL"));
        for (String[] row : new String[][]{{"rup", "rup", "今", "5000"}, {"rup", "rup", "金", "3000"}, {"vu;4", "vu;", "項", "4000"}, {"xu04", "xu0", "鍊", "700"}}) {
            addRow(row[0], row[1], row[2], Integer.parseInt(row[3]));
        }
        SearchServer server = phonetic();
        assertEquals("the keys are first", "金項鍊", server.getMappingByCode("rupvu;4xu04", true, false).get(1).getWord());
        assertTrue("without the tones", words(server.getMappingByCode("rupvu;xu0", true, false)).contains("金項鍊"));
        assertTrue(words(server.getRelatedByWord("金", "金", true)).contains("項鍊"));
    }

    /** As in the present search (DefaultChoiceTest): Space, Enter and the end key write an English word as typed. */
    @Test(timeout = 60000)
    public void anEnglishWordStaysAsTyped() throws Exception {
        // The table of this setUp has no English words. In LIME 7 they come with the supplied database.
        datasource.whileClosed(live -> change(live, "INSERT OR IGNORE INTO dictionary(word,basescore) VALUES('super',1)"));
        SearchServer server = new SearchServer(context);
        server.setTableName(LIME.DB_TABLE_PHONETIC, true, true);
        for (String keys : new String[]{"super", "super "}) {
            List<Mapping> list = server.getMappingByCode(keys, true, false);
            assertNotNull("你 stays on offer", find(list, "你"));
            assertNotNull("a list of lime-core", find(list, "你").getFound());
            assertTrue(keys, list.get(0).isDefaultChoice());
            assertEquals(0, LIMEService.defaultHighlightedCandidateIndex(list, false));
            assertEquals(keys, LIMEService.endkeyCommitCandidateForSuggestions(list).getWord());
        }
        for (String keys : new String[]{"su", "sucl", "suclcl"}) {
            List<Mapping> list = server.getMappingByCode(keys, true, false);
            assertNotNull(keys, list.get(1).getFound());
            assertFalse(keys, list.get(0).isDefaultChoice());
        }
        datasource.addRecord("phonetic", row("super", "super", "你噴"));
        List<Mapping> list = server.getMappingByCode("super", true, false);
        assertEquals("a known phrase of all keys", "你噴", list.get(1).getWord());
        assertFalse(list.get(0).isDefaultChoice());
    }

    /** 長 has the readings 5; and t;, and the other one is the first row of the word. */
    @Test(timeout = 60000)
    public void aPhraseOfTwoPicksHasTheReadingThatTheUserTyped() throws Exception {
        android.content.ContentValues other = row("t;6", "t;", "長");
        other.put("score", 9);
        datasource.addRecord("phonetic", other);
        datasource.addRecord("phonetic", row("5;3", "5;", "長"));
        datasource.addRecord("phonetic", row("1o4", "1o", "輩"));
        assertEquals("t;6", datasource.getMappingByWord("長", "phonetic").get(0).getCode());

        SearchServer server = new SearchServer(context);
        server.setTableName(LIME.DB_TABLE_PHONETIC, true, true);
        Mapping first = find(server.getMappingByCode("5;31o4", true, false), "長");
        assertEquals(3, server.getRealCodeLength(first, "5;31o4"));
        learn(server, first, find(server.getMappingByCode("1o4", true, false), "輩"));
        assertTrue(datasource.getMappingByWord("長輩", "phonetic").isEmpty());
        assertTrue(learned().contains("|長輩"));

        Mapping pair = find(server.getMappingByCode("5;31o4cl3", true, false), "長輩");
        assertArrayEquals(new String[]{"5;", "1o"}, pair.getReadings());
        assertEquals(6, server.getRealCodeLength(pair, "5;31o4cl3"));
        learn(server, pair, find(server.getMappingByCode("cl3", true, false), "好"));
        assertTrue(datasource.getMappingByWord("長輩好", "phonetic").isEmpty());
        assertTrue(learned().contains("|長輩好"));
    }

    @Test(timeout = 60000)
    public void learningPhraseKeepsEveryExistingAndHandAddedTableRow() throws Exception {
        SearchServer server = phonetic();
        datasource.addRecord("phonetic", row("su3cl4", "sucl", "你號"));
        Mapping old = find(server.getMappingByCode("su3cl4", true, false), "你號");
        assertNotNull(old);
        learn(server, find(server.getMappingByCode("su3", true, false), "妳"),
                find(server.getMappingByCode("cl4", true, false), "號"));

        assertEquals(1, datasource.getMappingByWord("你號", "phonetic").size());
        assertEquals("su3cl4", datasource.getMappingByWord("你號", "phonetic").get(0).getCode());
        assertTrue(datasource.getMappingByWord("妳號", "phonetic").isEmpty());
        assertTrue(learned().contains("|妳號"));
        Set<String> results = new HashSet<>(words(server.getMappingByCode("su3cl4", true, false)));
        assertTrue(results.contains("你號"));
        assertTrue(results.contains("妳號"));
    }

    @Test(timeout = 60000)
    public void learningPhraseWaitsForTheFirstStart() throws Exception {
        SearchServer server = phonetic();
        Mapping first = find(server.getMappingByCode("su3", true, false), "妳");
        Mapping second = find(server.getMappingByCode("cl4", true, false), "號");
        try (SQLiteDatabase db = SQLiteDatabase.openDatabase(live().getPath(), null, SQLiteDatabase.OPEN_READWRITE)) {
            db.delete("metadata", "key=?", new String[]{"lime_first_start"});
        }

        learn(server, first, second);
        assertFalse(learned().contains("|妳號"));
        assertTrue(DBServer.getInstance(context).datasource.runFirstStart());
        assertTrue(learned().contains("|妳號"));
        assertTrue(datasource.getMappingByWord("妳號", "phonetic").isEmpty());
    }

    @Test(timeout = 90000)
    public void newPhraseLearningWorksAcrossInputMethods() throws Exception {
        addGoWhere();
        SearchServer server = phonetic();
        String[][] inputs = {{"dayi", "f;", "obp", "f;obp"}, {"phonetic", "fm4", "s83", "fm4s83"},
                {"cj", "gi", "rsql", "girsql"}, {"array", "rx", ";g", "rx;g"}};
        for (int index = 0; index < inputs.length; index++) {
            String[] input = inputs[index];
            server.setTableName(input[0], true, true);
            datasource.setTableName(input[0]);
            Mapping first = find(server.getMappingByCode(input[1], true, false), "去");
            Mapping second = find(server.getMappingByCode(input[2], true, false), "哪");
            assertNotNull(input[0] + input[1], first);
            assertNotNull(input[0] + input[2], second);
            learn(server, first, second);
            waitForUses("去哪", index + 1);
            assertTrue(input[0], datasource.getMappingByWord("去哪", input[0]).isEmpty());
            assertNotNull(input[0] + input[3], find(server.getMappingByCode(input[3], true, false), "去哪"));
        }
    }

    /** Issue 467: above the pair score of 20, each use of the pair counts the joined phrase one time, with and without 自動學習新詞. */
    @Test(timeout = 90000)
    public void aUseOfALearnedPairCountsThePhraseOneTime() throws Exception {
        // Without 自動學習新詞 only a phrase that the model knows counts.
        datasource.whileClosed(live -> change(live, "INSERT OR REPLACE INTO ngram(context,word,basescore) VALUES('','尼號',-3)"));
        try {
            for (boolean learnsNew : new boolean[]{true, false}) {
                settings.edit().putBoolean("learn_phrase", learnsNew).commit();
                SearchServer server = phonetic();
                String first = learnsNew ? "妳" : "尼";
                for (int use = 1; use <= 23; use++) {
                    for (String[] one : new String[][]{{first, "su3"}, {"號", "cl4"}}) {
                        Mapping picked = new Mapping();
                        picked.setId("1");
                        picked.setCode(one[1]);
                        picked.setWord(one[0]);
                        picked.setExactMatchToCodeRecord();
                        server.learnRelatedPhraseAndUpdateScore(picked);
                    }
                    server.postFinishInput();
                    String pair = "SELECT userscore FROM ngram WHERE context='" + first + "' AND word='號'";
                    waitFor(pair, Collections.singletonList(String.valueOf(use)));
                    assertEquals("use " + use + ", 自動學習新詞 " + learnsNew, Math.max(use - 20, 0), uses(first + "號"));
                }
            }
        } finally {
            settings.edit().remove("learn_phrase").commit();
        }
    }

    /**
     * Issue 467: one input with two picks counts the phrase one time, below and above the pair score of 20. The session of lime-core counts it,
     * and LIME counts it if a pick is not from the session. The keyboard also gives each pick to the list of continuous typing and to the pairs.
     */
    @Test(timeout = 120000)
    public void aContinuousInputCountsThePhraseOneTime() throws Exception {
        // Without 自動學習新詞 only a phrase that the model knows counts.
        datasource.whileClosed(live -> change(live, "INSERT OR REPLACE INTO ngram(context,word,basescore) VALUES('','尼號',-3)"));
        datasource.addRecord("phonetic", row("cl4", "cl", "號"));
        try {
            for (boolean learnsNew : new boolean[]{true, false}) {
                settings.edit().putBoolean("learn_phrase", learnsNew).commit();
                SearchServer server = phonetic();
                String first = learnsNew ? "妳" : "尼";
                for (int use = 1; use <= 23; use++) {
                    String keys = "su3cl4";
                    for (int index = 0; index < 2; index++) {
                        Mapping picked = find(search(keys), index == 0 ? first : "號");
                        assertNotNull(keys, picked);
                        int length = server.getRealCodeLength(picked, keys);
                        if (index == 1 && use % 2 == 0) picked.setFound(null); // As a candidate that is not from the session
                        server.commit(picked, true, false, () -> { });
                        if (learnsNew) server.addLDPhrase(picked, index == 1);
                        server.learnRelatedPhraseAndUpdateScore(picked);
                        keys = keys.substring(length);
                    }
                    server.postFinishInput();
                    waitFor("SELECT userscore FROM ngram WHERE context='" + first + "' AND word='號'", Collections.singletonList(String.valueOf(use)));
                    assertEquals("use " + use + ", 自動學習新詞 " + learnsNew, use, uses(first + "號"));
                }
            }
        } finally {
            settings.edit().remove("learn_phrase").commit();
        }
    }

    private static void learn(SearchServer server, Mapping first, Mapping second) throws Exception {
        assertNotNull(first);
        assertNotNull(second);
        server.addLDPhrase(first, false);
        server.addLDPhrase(second, true);
        server.postFinishInput();
    }

    /** The learning has its own thread. */
    private List<String> codes(String word, int count) {
        List<String> codes = new ArrayList<>();
        for (long end = SystemClock.elapsedRealtime() + 10_000; codes.size() < count && SystemClock.elapsedRealtime() < end; SystemClock.sleep(50)) {
            codes.clear();
            for (Mapping row : datasource.getMappingByWord(word, "phonetic")) codes.add(row.getCode());
        }
        Collections.sort(codes);
        return codes;
    }

    /** A key can have two meanings there. The syllable shows the right one, and the learning gets the reading. */
    @Test(timeout = 60000)
    public void keyboardsWithTwoMeaningsHaveTheSearchToo() {
        for (String[] keyboard : new String[][]{{"hsu", "nehw", "nef"}, {"eten26", "nehz", "nej"}, {"eten26_symbol", "nehz", "nej"}}) {
            settings.edit().putString("phonetic_keyboard_type", keyboard[0]).commit();
            Mapping first = search(keyboard[1]).get(0);
            assertEquals(keyboard[0], "你好", first.getWord());
            assertEquals("sucl", first.getCode());
            assertArrayEquals(new String[]{"su", "cl"}, first.getReadings());
            assertTrue(first.isExactMatchToCodeRecord());
            assertEquals("su3", find(search(keyboard[2]), "你").getCode());
            assertEquals("the reading and not both meanings", "ㄋㄧˇ", datasource.keyToKeyName(keyboard[2], LIME.DB_TABLE_PHONETIC, true));
        }
    }

    /** Without them, LIME has no list yet. */
    @Test(timeout = 60000)
    public void theSearchNeedsTheFirstStartAndAnotherThread() {
        settings.edit().remove("phonetic_keyboard_type").commit();
        assertNotNull(datasource.searchLd("sucl", false, true, true, datasource.newLdSearch("sucl")));
        InstrumentationRegistry.getInstrumentation().runOnMainSync(() -> assertNull("never on the main thread", search("sucl")));
        FirstStart.enabled = false;
        assertNull(search("sucl"));
        FirstStart.enabled = true;
        assertNotNull(search("sucl"));
    }

    /** The other search waits up to 5 seconds then. */
    @Test(timeout = 60000)
    public void aBusyDatabaseSaysSoAtOnce() throws Exception {
        assertNotNull(search("sucl"));
        datasource.holdDBConnection(); // as during an import
        try {
            assertNotNull("the search goes on", search("suclsu"));
        } finally {
            datasource.unHoldDBConnection();
        }

        AtomicReference<AssertionError> error = new AtomicReference<>();
        datasource.whileClosed(live -> {
            Thread keyboard = new Thread(() -> {
                try {
                    assertNullAtOnce();
                } catch (AssertionError e) {
                    error.set(e);
                }
            });
            keyboard.start();
            try {
                keyboard.join(10_000);
            } catch (InterruptedException e) {
                throw new IOException(e);
            }
            assertFalse("the session is closed too", datasource.hasLdSession());
        });
        if (error.get() != null) throw error.get();
        assertNotNull(search("sucl"));
    }

    @Test(timeout = 60000)
    public void aChangeOfTheTableIsThereAtOnce() {
        assertNull(find(search("su"), "擬"));
        long id = datasource.addRecord("phonetic", row("su3", "su", "擬"));
        assertTrue(id > 0);
        assertNotNull("a new row", find(search("su"), "擬"));
        datasource.deleteRecord("phonetic", "_id=?", new String[]{String.valueOf(id)});
        assertNull("a deleted row", find(search("su"), "擬"));

        // A character with a longer code than all others
        assertNull(find(search("tj;4"), "創"));
        datasource.addRecord("phonetic", row("tj;4", "tj;", "創"));
        assertNotNull(find(search("tj;4"), "創"));
    }

    /** The keyboard says it after each commit and each cancel, on the main thread, also if a search runs. */
    @Test(timeout = 60000)
    public void theNextInputWorksAfterTheEndOfTheLast() {
        for (int i = 0; i < 50; i++) {
            assertEquals("你好", search("sucl").get(0).getWord());
            datasource.endLdInput();
            datasource.endLdInput();
            assertNotNull(find(search("su"), "你"));
            assertNotEquals("你好 is only a prediction", "你好", search("su").get(0).getWord());
            if (i % 2 == 0) datasource.endLdInput();
        }
    }

    /** The user types fast, and the threads come in the wrong order. No old one does the present search. */
    @Test(timeout = 60000)
    public void aSearchForAnOlderKeyEndsAtOnce() throws Exception {
        SearchServer server = new SearchServer(context);
        server.setTableName(LIME.DB_TABLE_PHONETIC, true, true);
        int second = server.newLdSearch("suc"), third = server.newLdSearch("sucl");
        assertEquals("你好", server.getMappingByCode("sucl", true, false, third).get(1).getWord());
        assertNull("the older key", server.getMappingByCode("suc", true, false, second));
        assertEquals("it stops only the older ones", "你好", server.getMappingByCode("sucl", true, false, third).get(1).getWord());
        assertTrue("no list, and not the present search", datasource.searchLd("suc", true, true, true, second).isEmpty());

        server.endLdInput(); // a commit, while the thread of the last key has not started yet
        assertNull(server.getMappingByCode("sucl", true, false, third));
        assertEquals("你好", server.getMappingByCode("sucl", true, false).get(1).getWord());
    }

    /** The keys that a pick takes, with tones, a Space and another keyboard. */
    @Test(timeout = 60000)
    public void aPickTakesItsKeys() throws Exception {
        SearchServer server = new SearchServer(context);
        server.setTableName(LIME.DB_TABLE_PHONETIC, true, true);
        for (String[] one : new String[][]{{"su3cl3", "你", "3"}, {"su3cl3", "你好", "6"}, {"sucl", "你", "2"}, {"su3cl", "你好", "5"}, {"sucl3", "你", "2"}}) {
            Mapping pick = find(server.getMappingByCode(one[0], true, false), one[1]);
            assertNotNull(one[0] + one[1], pick);
            assertEquals(one[0] + one[1], Integer.parseInt(one[2]), server.getRealCodeLength(pick, one[0]));
        }
        Mapping withSpace = find(server.getMappingByCode("sucl ", true, false), "你好");
        assertFalse(PhraseLearning.hasRemainder("sucl ", server.getRealCodeLength(withSpace, "sucl ")));
        settings.edit().putString("phonetic_keyboard_type", "eten").commit();
        List<Mapping> eten = server.getMappingByCode("nehz", true, false);
        assertEquals(2, server.getRealCodeLength(find(eten, "你"), "nehz"));
        assertEquals(4, server.getRealCodeLength(find(eten, "你好"), "nehz"));
    }

    // 快拼

    /** The switch off, a model without the index, and an index that lime-core cannot use: all lists are the ones of 連打 alone. */
    @Test(timeout = 60000)
    public void withoutTheSwitchOrTheIndexTheListsAreThoseOfLd() throws Exception {
        String[] keys = {"s", "su", "su3", "suc", "su3c", "sucl", "sucl ", "su3cl3", "su3cl4", "sc", "sc4", "sucls", "sus"};
        File file = new File(context.getCacheDir(), "ld-quick.db");
        try {
            makeModel(file);
            addPhrase(file);
            addTable(file, LIME.DB_TABLE_PHONETIC);
            addTable(file, LIME.DB_TABLE_CJ);
            List<List<String>> expected = lists(file, LIME.DB_TABLE_PHONETIC, false, LimeLd.QUICK_OFF, keys);
            assertTrue(expected.get(5).get(0).startsWith("你好/4/"));
            for (String one : expected.get(9)) assertFalse("sc is no 連打", one.startsWith("你好/"));
            assertEquals("a model without the index", expected, lists(file, LIME.DB_TABLE_PHONETIC, true, LimeLd.QUICK_NO_INDEX, keys));
            addIndex(file);
            assertEquals("the switch is off", expected, lists(file, LIME.DB_TABLE_PHONETIC, false, LimeLd.QUICK_OFF, keys));
            assertNotEquals(expected.get(9), lists(file, LIME.DB_TABLE_PHONETIC, true, LimeLd.QUICK_READY, keys).get(9));
            assertEquals("another table has no 快拼", lists(file, LIME.DB_TABLE_CJ, false, LimeLd.QUICK_OFF, "sc"),
                    lists(file, LIME.DB_TABLE_CJ, true, LimeLd.QUICK_OFF, "sc"));
            for (String damage : new String[]{"UPDATE metadata SET value='2' WHERE key='quick'", "DROP TABLE quick", "DROP TABLE quick_keys"}) {
                SQLiteDatabase.deleteDatabase(file);
                makeModel(file);
                addPhrase(file);
                addTable(file, LIME.DB_TABLE_PHONETIC);
                addIndex(file);
                change(file, damage);
                assertEquals(damage, expected, lists(file, LIME.DB_TABLE_PHONETIC, true, LimeLd.QUICK_NO_INDEX, keys));
            }
        } finally {
            SQLiteDatabase.deleteDatabase(file);
        }
    }

    /** Each list as text, with all that lime-core tells. */
    private static List<List<String>> lists(File file, String table, boolean quick, int state, String... keys) throws Exception {
        List<List<String>> lists = new ArrayList<>();
        LimeLd session = session(file, table, quick);
        try {
            assertEquals(state, session.quick);
            for (String one : keys) {
                List<String> list = new ArrayList<>();
                for (LimeLd.Found found : session.search(one)) list.add(found + "/" + Arrays.toString(found.cuts));
                lists.add(list);
            }
        } finally {
            session.close();
        }
        return lists;
    }

    private static void addTable(File file, String table) {
        change(file, "CREATE TABLE " + table + "(_id INTEGER PRIMARY KEY AUTOINCREMENT,code TEXT,code3r TEXT,word TEXT,score INTEGER,basescore INTEGER)",
                "INSERT INTO " + table + "(code,code3r,word,score,basescore) VALUES " + ROWS);
    }

    /** 你好 has three uses in the table, and 你號 none. One key of 快拼 is no reading, so nothing learns {@code sc} as the code of both characters. */
    @Test(timeout = 60000)
    public void quickIsInTheListIfTheSwitchIsOnAndTheModelHasTheIndex() throws Exception {
        datasource.whileClosed(live -> addPhrase(live));
        LdSearch.quick = false;
        assertEquals("你好", search("sucl").get(0).getWord());
        assertFalse("the switch is off", datasource.hasLdQuick());
        List<String> before = first(2, "suc");
        LdSearch.quick = true;
        assertEquals("你好", search("sucl").get(0).getWord());
        assertFalse("no index", datasource.hasLdQuick());
        datasource.whileClosed(live -> addIndex(live));

        for (String keys : new String[]{"sc", "sc4"}) { // No character has this tone, so it does not end 快拼.
            assertEquals(keys, Arrays.asList("你好", "你號"), first(2, keys));
        }
        assertTrue(datasource.hasLdQuick());
        assertEquals("連打 keeps its first places", before, first(2, "suc"));
        SearchServer server = phonetic();
        Mapping pair = find(server.getMappingByCode("sc", true, false), "你號");
        assertNotNull(pair);
        assertEquals(LimeLd.SHORT_CODE, pair.getFound().flags);
        assertArrayEquals(new int[]{1, 1}, pair.getFound().cuts);
        assertArrayEquals(new String[]{"", ""}, pair.getReadings());
        assertTrue(pair.isExactMatchToCodeRecord());
        assertEquals(2, server.getRealCodeLength(pair, "sc"));
        learn(server, pair, find(server.getMappingByCode("cl3", true, false), "好"));
        assertTrue(datasource.getMappingByWord("你號好", "phonetic").isEmpty());
        assertTrue(learned().contains("|你號好"));

        int count = 0;
        while (!first(1, "sc").get(0).equals("你號")) {
            assertTrue("你好 has 3 uses", count < 8);
            pick(server, "sc", "你號", true, () -> { });
            server.endLdInput();
            waitForUses("你號", ++count);
        }
        assertTrue(count > 0);
        LdSearch.quick = false;
        assertNotNull(search("sucl"));
        assertFalse("the switch makes a new session", datasource.hasLdQuick());
    }

    private static void addPhrase(File file) {
        change(file, "INSERT INTO ngram(context,word,basescore) VALUES('','你號',-3.8)");
    }

    /** The form 1 of scripts/build_quick_index.py in lime-core */
    private static void addIndex(File file) {
        change(file, "CREATE TABLE quick(code TEXT PRIMARY KEY,words TEXT NOT NULL) WITHOUT ROWID",
                "CREATE TABLE quick_keys(word TEXT PRIMARY KEY,keys TEXT NOT NULL) WITHOUT ROWID",
                "INSERT INTO quick VALUES('sc','你好 你號')",
                "INSERT INTO quick_keys VALUES('你','s'),('妳','s'),('尼','s'),('好','c'),('號','c')",
                "INSERT INTO metadata VALUES('quick','1')");
    }

    /** As after an import */
    static final String FORGET_FIRST_START = "DELETE FROM metadata WHERE key='lime_first_start'";

    /** Without a WAL, as in {@link #makeModel}. */
    static void change(File file, String... statements) {
        try (SQLiteDatabase db = SQLiteDatabase.openDatabase(file.getPath(), null, SQLiteDatabase.OPEN_READWRITE)) {
            db.disableWriteAheadLogging();
            db.rawQuery("PRAGMA journal_mode=DELETE", null).close();
            for (String statement : statements) db.execSQL(statement);
        }
    }

    // The learning of lime-core

    /** The session counts it: 你 leaves cl4, and 號 takes them. */
    @Test(timeout = 60000)
    public void twoPicksOfOneInputAreOneUse() throws Exception {
        SearchServer server = phonetic();
        pick(server, "su3cl4", "你", true, () -> { });
        pick(server, "cl4", "號", true, () -> { });
        server.endLdInput();
        waitForUses("你號", 1);
        assertTrue("and the search has it", (find(search("su3cl4"), "你號").getFound().sources & LimeLd.LEARNED) != 0);

        assertEquals("你號", first());
        pick(server, "su3cl4", "你號", true, () -> { });
        server.newLdSearch("su3"); // a new input, and then the user stops
        server.endLdInput();
        pickYouAndGood(server);
        waitForUses("你好", 4); // three of the table
        assertEquals("the first result confirms the order and teaches nothing", 1, uses("你號"));
    }

    /** lime-core takes no key between a pick and its end. The key waits, and the phrase stays complete. */
    @Test(timeout = 60000)
    public void aKeyDuringTheCommitComesAfterIt() throws Exception {
        SearchServer server = phonetic();
        pick(server, "su3cl", "你", true, () -> server.newLdSearch("cl4"));
        Mapping second = find(datasource.searchLd("cl4", true, true, true, datasource.newLdSearch("cl4")), "號");
        assertNotNull(second);
        server.commit(second, true, false, () -> { });
        server.endLdInput();
        waitForUses("你號", 1);
    }

    /** The keys stay, so the user can pick again. */
    @Test(timeout = 60000)
    public void aCommitThatFailsIsNoPick() throws Exception {
        SearchServer server = phonetic();
        assertThrows(IllegalStateException.class, () -> pick(server, "su3cl4", "你號", true, () -> {
            throw new IllegalStateException("made up");
        }));
        assertNotNull(find(search("su3cl4"), "你"));
        pick(server, "su3cl4", "你號", true, () -> { });
        server.endLdInput();
        waitForUses("你號", 1);
    }

    /** A pick from the present search, also only one of them: LIME counts the whole input, and the session nothing. */
    @Test(timeout = 60000)
    public void aPickOfThePresentSearchMakesLimeCountTheInput() throws Exception {
        SearchServer server = phonetic();
        pick(server, "su3cl4", "你", false, () -> { });
        pick(server, "cl4", "號", true, () -> { });
        server.endLdInput();
        waitForUses("你號", 1);
        pick(server, "su3cl4", "你", true, () -> { });
        pick(server, "cl4", "號", false, () -> { });
        server.endLdInput();
        waitForUses("你號", 2);
        pick(server, "su3cl4", "你", true, () -> { });
        datasource.whileClosed(live -> { }); // a new session, which does not know 你
        pick(server, "cl4", "號", true, () -> { });
        server.endLdInput();
        waitForUses("你號", 3);
        pick(server, "su3cl4", "你", true, () -> { // a new session during the commit
            try {
                datasource.whileClosed(live -> { });
            } catch (IOException e) {
                throw new AssertionError(e);
            }
        });
        pick(server, "cl4", "號", true, () -> { });
        server.endLdInput();
        waitForUses("你號", 4);
    }

    /** 許氏, 倚天 26 and the tables without 連打 have no session. */
    @Test(timeout = 60000)
    public void otherTablesLearnPhrasesToo() throws Exception {
        SearchServer server = phonetic();
        datasource.setTableName("cj");
        Mapping word = new Mapping();
        word.setCode("abc");
        word.setExactMatchToCodeRecord();
        for (String text : new String[]{"板橋", "板", "😀😀", "ab", "一二三四五", "3C店", "新店", "陳醫師"}) {
            word.setWord(text);
            server.newLdSearch("abc");
            server.commit(new Mapping(word), true, text.equals("新店"), () -> { });
            server.endLdInput();
        }
        waitForUses("陳醫師", 1);
        assertEquals(1, uses("板橋"));
        for (String text : new String[]{"一二三四五", "3C店"}) assertEquals("2 to 8 characters with a Chinese one", 1, uses(text));
        for (String text : new String[]{"板", "😀😀", "ab"}) assertEquals(text, 0, uses(text));
        assertEquals("the first result only confirms the order", 0, uses("新店"));
        word.setWord("關聯");
        word.setRelatedPhraseRecord();
        server.commit(word, false, false, () -> { });
        server.endLdInput();
        datasource.learnLdPhrases(Arrays.asList("三二一二三", "分開"), false); // LIME joined them, so only 2 to 4 characters count.
        waitForUses("分開", 1);
        assertEquals(0, uses("關聯"));
        assertEquals(0, uses("三二一二三"));
    }

    /** 自動學習新詞 is off: the known phrases still count. */
    @Test(timeout = 60000)
    public void withoutNewPhrasesTheKnownOnesCount() throws Exception {
        SearchServer server = phonetic();
        settings.edit().putBoolean("learn_phrase", false).commit();
        try {
            for (String[] input : new String[][]{{"su3cl4", "你", "cl4", "號"}, {"su3cl3", "你", "cl3", "好"}}) {
                pick(server, input[0], input[1], true, () -> { });
                pick(server, input[2], input[3], true, () -> { });
                server.endLdInput();
            }
            waitForUses("你好", 4);
            assertEquals(0, uses("你號"));
        } finally {
            settings.edit().remove("learn_phrase").commit();
        }
    }

    /** A restore: what was typed before it does not come into the restored learning. A damaged file is no restore. */
    @Test(timeout = 60000)
    public void aRestoreDropsWhatWasTypedBefore() throws Exception {
        assertNotNull(search("su"));
        File copy = new File(context.getCacheDir(), "restored.db");
        LimeLearn before = LimeLearn.open(live(), 0), other = LimeLearn.open(live(), 0);
        try {
            assertTrue("it has no effect", before.addPhrase("你", true));
            assertTrue(before.addPhrase("你號", false));
            assertTrue(other.addPhrase("你號", false));
            datasource.whileClosed(live -> {
                write(read(new FileInputStream(live)), copy);
                LimeCore.restored(copy, live).orThrow();
            });
            LimeLd.Failure failure = assertThrows(LimeLd.Failure.class, () -> other.apply(copy));
            assertEquals(LimeCore.OUTDATED, failure.code);
            before.apply(live());
            before.apply(live()); // It counts one time.
            assertEquals(1, uses("你號"));
        } finally {
            before.free();
            other.free();
            assertTrue(copy.delete());
        }
        LimeLd.Failure missing = assertThrows(LimeLd.Failure.class, () -> LimeLearn.open(copy, 0));
        assertEquals(LimeCore.NO_DATABASE, missing.code);
    }

    /** No write of any kind, and nothing waits for the next field. */
    @Test(timeout = 60000)
    public void aPrivateFieldStoresNothing() throws Exception {
        SearchServer server = phonetic();
        search("su3cl4");
        SystemClock.sleep(500); // The first search can still write.
        try (SQLiteDatabase db = SQLiteDatabase.openDatabase(live().getPath(), null, SQLiteDatabase.OPEN_READWRITE | SQLiteDatabase.WAL_WITH_ONE_CONNECTION)) {
            String version = "PRAGMA data_version", pairs = "SELECT count(*) FROM ngram WHERE context='你' AND word='號'";
            String before = column(db, version).get(0), pairsBefore = column(db, pairs).get(0);
            server.setPrivateField(true);
            typeAndEnd(server);
            SystemClock.sleep(2000);
            assertEquals("no connection wrote into lime.db", before, column(db, version).get(0));

            server.setPrivateField(false);
            pickYouAndGood(server);
            server.postFinishInput();
            waitForUses("你好", 4); // three of the table
            SystemClock.sleep(500);
            assertEquals(0, uses("你號"));
            assertEquals(pairsBefore, column(db, pairs).get(0));
            assertEquals(0, datasource.getEmojiUseCountForTest("😀"));

            // The same input in another field is learned, so the test can see it.
            typeAndEnd(server);
            for (long end = SystemClock.elapsedRealtime() + 10_000; SystemClock.elapsedRealtime() < end
                    && (uses("你號") == 0 || datasource.getEmojiUseCountForTest("😀") == 0); ) SystemClock.sleep(50);
            assertTrue(uses("你號") > 0);
            assertEquals(1, datasource.getEmojiUseCountForTest("😀"));
        }
    }

    /** A supplied phrase and a joined one that the user never picked cannot be removed. A pick does not change that for a supplied one. */
    @Test(timeout = 60000)
    public void aSuppliedOrJoinedPhraseCannotBeRemoved() throws Exception {
        SearchServer server = phonetic();
        for (String[] one : new String[][]{{"su3cl3", "你好"}, {"su3cl4", "你號"}}) {
            Mapping phrase = find(search(one[0]), one[1]);
            assertFalse(one[1], LimeDB.isRemovable(phrase));
            assertFalse(one[1], server.removeLearned(phrase));
            assertTrue(one[1], words(search(one[0])).contains(one[1]));
        }
        pick(server, "su3cl3", "你好", true, () -> { });
        server.endLdInput();
        waitForUses("你好", 3); // From the first start. A pick of the first result does not count.
        assertFalse("supplied, also after a pick", server.canRemove(find(search("su3cl3"), "你好")));
    }

    /** 編輯字碼: a new code, a changed one, and a removed one. */
    @Test(timeout = 60000)
    public void theCodesOfAWordCanBeAddedChangedAndRemoved() throws Exception {
        SearchServer server = phonetic();
        List<String> before = server.codes("你好");
        assertTrue(server.changeCode("你好", null, "zzz"));
        assertFalse("it is there", server.changeCode("你好", null, "zzz"));
        assertTrue(server.codes("你好").contains("zzz"));
        assertTrue(words(search("zzz")).contains("你好"));
        assertTrue(server.changeCode("你好", "zzz", "zzx"));
        assertTrue(server.codes("你好").contains("zzx"));
        assertFalse(server.codes("你好").contains("zzz"));
        assertTrue(server.changeCode("你好", "zzx", null));
        assertEquals(before, server.codes("你好"));
        server.setPrivateField(true);
        assertFalse(server.changeCode("你好", null, "zzz"));
        server.setPrivateField(false);
    }

    /** The keys of the panel are those of the user's layout, and the code stays a code of the table. */
    @Test(timeout = 60000)
    public void theCodeKeysFollowThePhoneticLayout() throws Exception {
        SearchServer server = phonetic();
        for (String[] layout : new String[][]{{"phonetic", "s"}, {"eten", "n"}, {"hsu", ""}, {"eten26", ""}}) {
            settings.edit().putString("phonetic_keyboard_type", layout[0]).commit();
            String[] found = null;
            for (String[] key : server.codeKeys()) if (key[0].equals("s")) found = key;
            assertArrayEquals(layout[0], new String[]{"s", "ㄋ", layout[1]}, found);
        }
    }

    /** A code of 編輯字碼 is a wish to have the word, so a removed phrase comes back. */
    @Test(timeout = 60000)
    public void aNewCodeTakesBackARemoval() throws Exception {
        SearchServer server = phonetic();
        pick(server, "su3cl4", "你", true, () -> { });
        pick(server, "cl4", "號", true, () -> { });
        server.endLdInput();
        waitForUses("你號", 1);
        assertTrue(server.removeLearned(find(search("su3cl4"), "你號")));
        assertFalse(words(search("su3cl4")).contains("你號"));
        assertTrue(server.changeCode("你號", null, "zzz"));
        assertTrue(words(search("su3cl4")).contains("你號"));
        assertTrue(words(search("zzz")).contains("你號"));
    }

    /** 注音 without a tone is searched with its own column, which follows a changed code. */
    @Test(timeout = 60000)
    public void aChangedCodeIsFoundWithoutItsTone() throws Exception {
        SearchServer server = phonetic();
        assertTrue(server.changeCode("你好", null, "1j4"));
        assertTrue(words(search("1j")).contains("你好"));
        assertTrue(server.changeCode("你好", "1j4", "2j4"));
        assertTrue(words(search("2j")).contains("你好"));
        assertFalse(words(search("1j")).contains("你好"));
    }

    /** ×: neither the search nor the learning brings the phrase back, and its characters stay. 記住新詞 brings it back. */
    @Test(timeout = 60000)
    public void aRemovedPhraseStaysAwayUntilTheUserWantsItAgain() throws Exception {
        SearchServer server = phonetic();
        assertFalse("LIME only joins it now", LimeDB.isRemovable(find(search("su3cl4"), "你號")));
        pick(server, "su3cl4", "你", true, () -> { });
        pick(server, "cl4", "號", true, () -> { });
        server.endLdInput();
        waitForUses("你號", 1);
        List<Mapping> list = search("su3cl4");
        Mapping learned = find(list, "你號"), character = find(list, "你");
        assertTrue(LimeDB.isRemovable(learned));
        assertFalse("the user taught it", server.isModelPhrase("你號"));
        assertFalse("a character", LimeDB.isRemovable(character));
        assertFalse("a phrase of the table", LimeDB.isRemovable(find(search("su3cl3"), "你好")));
        assertFalse(datasource.removeLearned(character));
        server.setPrivateField(true);
        assertFalse(server.removeLearned(learned));
        assertFalse(server.remember(units("su3", "你", "cl4", "號")));
        server.setPrivateField(false);
        assertTrue(server.removeLearned(learned));
        assertFalse(words(search("su3cl4")).contains("你號"));
        assertTrue(words(search("su3cl4")).contains("你"));
        pick(server, "su3cl4", "你", true, () -> { });
        pick(server, "cl4", "號", true, () -> { });
        server.endLdInput();
        SystemClock.sleep(1000);
        assertFalse("learned again", words(search("su3cl4")).contains("你號"));

        assertFalse("no code", server.remember(units("su3", "你", "", "號")));
        assertTrue(server.remember(units("su3", "你", "cl4", "號")));
        assertEquals("你號", first());
        assertFalse("no Chinese character", server.remember(units("a", "3", "b", "C")));
        assertTrue("only a Chinese character needs a code", server.remember(units("", "3", "", "C", "su3", "你")));
    }

    /** The first choice, after the typed keys */
    private String first() {
        for (Mapping one : search("su3cl4")) if (!one.isComposingCodeRecord()) return one.getWord();
        return null;
    }

    private static List<LimePhrases.Unit> units(String... keysAndCharacters) {
        List<LimePhrases.Unit> units = new ArrayList<>();
        for (int i = 0; i < keysAndCharacters.length; i += 2) units.add(new LimePhrases.Unit(keysAndCharacters[i], keysAndCharacters[i + 1]));
        return units;
    }

    /** The typed keys can be without a tone, or unknown. 記住新詞 needs the complete code of each character. */
    @Test(timeout = 60000)
    public void theUnitsOfAPhraseHaveCompleteCodes() {
        List<LimePhrases.Unit> typed = LimeDB.typedUnits(find(search("sucl4"), "你號"));
        assertEquals(units("su", "你", "cl4", "號"), typed);
        typed.addAll(units("", "尼", "su3", "龘"));
        List<LimePhrases.Unit> complete = datasource.completeUnits(typed);
        assertEquals(units("su3", "你", "cl4", "號", "su6", "尼", "", "龘"), complete);
        assertEquals(units("su3", "你", "su3", "妳", "su6", "尼"), datasource.charactersLike(complete.get(0)));
    }

    /** All that the keyboard tells the learning in one field */
    private void typeAndEnd(SearchServer server) throws Exception {
        Mapping first = find(search("su3cl4"), "你");
        pick(server, "su3cl4", "你", true, () -> { });
        server.addLDPhrase(first, false);
        Mapping second = find(search("cl4"), "號");
        pick(server, "cl4", "號", true, () -> { });
        server.addLDPhrase(second, true);
        server.learnRelatedPhraseAndUpdateScore(first);
        server.learnRelatedPhraseAndUpdateScore(second);
        server.learnRelatedPhraseAndUpdateScore(find(search("su3"), "妳"));
        server.recordEmojiUsage("😀");
        server.recordEnglishUsage("the");
        server.postFinishInput();
    }

    private void pickYouAndGood(SearchServer server) {
        pick(server, "su3cl3", "你", true, () -> { });
        pick(server, "cl3", "好", true, () -> { });
        server.endLdInput();
    }

    private SearchServer phonetic() throws Exception {
        SearchServer server = new SearchServer(context);
        server.setTableName(LIME.DB_TABLE_PHONETIC, true, true);
        return server;
    }

    /** As the keyboard: the search for these keys, and a pick of the list. */
    private void pick(SearchServer server, String keys, String word, boolean fromLimeCore, Runnable commitText) {
        Mapping picked = find(search(keys), word);
        assertNotNull(keys + word, picked);
        assertNotNull(picked.getFound());
        if (!fromLimeCore) picked.setFound(null);
        server.commit(picked, true, false, commitText);
    }

    /** The learning has its own thread. */
    private void waitForUses(String phrase, int count) throws Exception {
        int found = -1;
        for (long end = SystemClock.elapsedRealtime() + 10_000; found != count && SystemClock.elapsedRealtime() < end; SystemClock.sleep(50)) {
            found = uses(phrase);
        }
        assertEquals(phrase, count, found);
    }

    private int uses(String phrase) throws Exception {
        // Not with whileClosed: the thread of the learning does not wait for the file, and then the phrase waits for the next input.
        try (SQLiteDatabase db = SQLiteDatabase.openDatabase(live().getPath(), null, SQLiteDatabase.OPEN_READWRITE | SQLiteDatabase.WAL_WITH_ONE_CONNECTION);
             android.database.Cursor row = db.rawQuery("SELECT userscore FROM ngram WHERE context='' AND word=?", new String[]{phrase})) {
            return row.moveToFirst() ? row.getInt(0) : 0;
        }
    }

    // The order of a list: ngram has the picks, and the score of the row stays. docs/ONE_LEARNING_RULE.md of lime-core, section 10

    private static final String PLACES = "SELECT context||'|'||word||'|'||userscore FROM ngram WHERE context LIKE '@#%' ORDER BY 1",
            SCORES = "SELECT code||'|'||word||'|'||score FROM phonetic WHERE code IN ('su3','su6','cl3','cl4','sucl','su3cl3') ORDER BY 1",
            LEARNING = "SELECT context||'|'||word||'|'||userscore||'|'||ifnull(customorder,'') FROM ngram ORDER BY 1";
    /** From the scores of the made-up table, by the first start */
    private static final String[] OLD_PLACES = {"@#phonetic/su3cl3|你好|3", "@#phonetic/su6|尼|2"};

    private static List<String> places(String... more) {
        List<String> all = new ArrayList<>(Arrays.asList(OLD_PLACES));
        all.addAll(Arrays.asList(more));
        Collections.sort(all);
        return all;
    }

    private static List<String> live(String query) {
        try (SQLiteDatabase db = SQLiteDatabase.openDatabase(live().getPath(), null, SQLiteDatabase.OPEN_READWRITE | SQLiteDatabase.WAL_WITH_ONE_CONNECTION)) {
            return column(db, query);
        }
    }

    /** As the keyboard, for an input with one pick */
    private Mapping take(SearchServer server, String keys, String word) throws Exception {
        Mapping picked = find(search(keys), word);
        assertNotNull(keys + word, picked);
        server.commit(picked, true, false, () -> { });
        server.learnRelatedPhraseAndUpdateScore(picked);
        server.postFinishInput();
        return picked;
    }

    /** The learning has its own threads. */
    private static void waitFor(String query, List<String> expected) {
        for (long end = SystemClock.elapsedRealtime() + 10_000; !live(query).equals(expected) && SystemClock.elapsedRealtime() < end; ) SystemClock.sleep(50);
        SystemClock.sleep(500); // Nothing more comes.
        assertEquals(expected, live(query));
    }

    @Test(timeout = 60000)
    public void aPickOfTheSecondResultMakesItTheFirst() throws Exception {
        List<String> scores = live(SCORES);
        assertEquals(Arrays.asList("你", "妳"), first(2, "su3"));
        take(phonetic(), "su3", "妳");
        waitFor(PLACES, places("@#phonetic/su3|妳|1"));
        assertEquals(Arrays.asList("妳", "你"), first(2, "su3"));
        assertEquals("the table stays", scores, live(SCORES));
        assertEquals("the page of the table shows the picks", 1, datasource.getMappingByWord("妳", "phonetic").get(0).getScore());
        assertEquals(1, datasource.getRecordList("phonetic", "妳", false, 0, 0).get(0).getScore());
        assertEquals("the correction in 記住新詞 has the same order", units("su3", "你", "su3", "妳", "su6", "尼"),
                datasource.charactersLike(new LimePhrases.Unit("su3", "你")));
        assertEquals(units("su6", "尼", "su3", "妳", "su3", "你"), datasource.charactersLike(new LimePhrases.Unit("su6", "尼")));

        // The word was in the table before, and a new use of it is only in ngram too.
        datasource.addOrUpdateMappingRecord("phonetic", "su3", "妳", -1);
        assertEquals(scores, live(SCORES));
    }

    /** As in LIME 6, each pick counts. So one pick of the second result does not change the order after it. */
    @Test(timeout = 60000)
    public void aPickOfTheFirstResultCounts() throws Exception {
        List<String> scores = live(SCORES);
        SearchServer server = phonetic();
        take(server, "su3", "你");
        waitFor(PLACES, places("@#phonetic/su3|你|1"));
        take(server, "su3", "妳");
        waitFor(PLACES, places("@#phonetic/su3|你|1", "@#phonetic/su3|妳|1"));
        assertEquals(Arrays.asList("你", "妳"), first(2, "su3"));
        assertEquals(scores, live(SCORES));
    }

    /** For LIME 6 it was a built phrase, so its first character counts. The model of a new installation has 你好, and the new table of 注音 does not. */
    @Test(timeout = 60000)
    public void aPhraseOnlyInTheModelCountsItsFirstCharacter() throws Exception {
        datasource.whileClosed(live -> change(live, "INSERT OR REPLACE INTO ngram(context,word,basescore) VALUES('','妳好',-0.5)"));
        assertEquals("only LIME_LD_MODEL", LimeLd.MODEL, find(search("su3cl3"), "妳好").getFound().sources);
        take(phonetic(), "su3cl3", "妳好");
        waitFor(PLACES, places("@#phonetic/su3|妳|1"));
        settings.edit().putBoolean("learn_phrase", false).commit();
        try {
            take(phonetic(), "su3cl3", "妳好");
            waitFor(PLACES, places("@#phonetic/su3|妳|1")); // 自動學習新詞 is off
        } finally {
            settings.edit().remove("learn_phrase").commit();
        }
    }

    /** The place needs the code of the row. The typed keys have no tone. */
    @Test(timeout = 60000)
    public void aPickWithoutAToneCountsForTheRow() throws Exception {
        assertEquals(Arrays.asList("好", "號"), first(2, "cl"));
        SearchServer server = phonetic();
        take(server, "cl", "號");
        waitFor(PLACES, places("@#phonetic/cl4|號|1"));
        assertEquals(Arrays.asList("號", "好"), first(2, "cl"));
        take(server, "su", "妳");
        waitFor(PLACES, places("@#phonetic/cl4|號|1", "@#phonetic/su3|妳|1"));
        assertEquals("with the tone", Arrays.asList("妳", "你"), first(2, "su3"));
    }

    /** The session counts the phrase, and LIME itself does not. */
    @Test(timeout = 60000)
    public void aPhraseOfTheSessionCountsOnce() throws Exception {
        take(phonetic(), "su3cl4", "你號");
        waitForUses("你號", 1);
        SystemClock.sleep(500);
        assertEquals(1, uses("你號"));
        assertEquals("it has no row, and its first character counts as in LIME 6", places("@#phonetic/su3|你|1"), live(PLACES));
    }

    /** The first start takes the score, so nothing is lost. */
    @Test(timeout = 60000)
    public void aPickBeforeTheFirstStartIsCompleteRaisesTheScore() throws Exception {
        datasource.whileClosed(live -> change(live, FORGET_FIRST_START));
        take(phonetic(), "su3", "妳");
        waitFor(SCORES, Arrays.asList("cl3|好|0", "cl4|號|0", "su3cl3|你好|3", "su3|你|0", "su3|妳|1", "su6|尼|2"));
        assertEquals(places(), live(PLACES));
        assertTrue(DBServer.getInstance(context).runFirstStart());
        assertEquals(places("@#phonetic/su3|妳|1"), live(PLACES));
        assertEquals(Arrays.asList("妳", "你"), first(2, "su3"));
    }

    /** The first character of a phrase that LIME built counts in this time too, and only with 自動學習新詞. */
    @Test(timeout = 60000)
    public void aBuiltPhraseBeforeTheFirstStartIsCompleteRaisesTheScoreOfItsStart() throws Exception {
        List<String> scores = live(SCORES);
        datasource.whileClosed(live -> change(live, FORGET_FIRST_START));
        settings.edit().putBoolean("learn_phrase", false).commit();
        try {
            assertTrue((take(phonetic(), "su3cl4", "你號").getFound().sources & LimeLd.BUILT) != 0);
            SystemClock.sleep(500);
            assertEquals(scores, live(SCORES));
        } finally {
            settings.edit().remove("learn_phrase").commit();
        }
        take(phonetic(), "su3cl4", "你號");
        waitFor(SCORES, Arrays.asList("cl3|好|0", "cl4|號|0", "su3cl3|你好|3", "su3|你|1", "su3|妳|0", "su6|尼|2"));
        assertEquals(places(), live(PLACES));
        assertTrue(DBServer.getInstance(context).runFirstStart());
        assertEquals(places("@#phonetic/su3|你|1"), live(PLACES));
        // The phrase waited for the first start. It comes with the next input, and only the one from after the switch was on.
        search("su3");
        datasource.endLdInput();
        waitForUses("你號", 1);
        SystemClock.sleep(500);
        assertEquals(1, uses("你號"));
    }

    /** As in LIME 6, 啟動選取排序 changes only the list, so a pick counts also while it is off. */
    @Test(timeout = 60000)
    public void withoutTheOrderAPickCountsToo() throws Exception {
        int count = 0;
        for (String other : new String[]{"learning_switch", "physical_keyboard_sort"}) {
            boolean screen = other.equals("learning_switch");
            settings.edit().putBoolean(other, false).commit();
            try {
                Mapping picked = find(datasource.searchLd("su3", screen, true, true, datasource.newLdSearch("su3")), "你");
                phonetic().learnRelatedPhraseAndUpdateScore(picked);
                waitFor(PLACES, places("@#phonetic/su3|你|" + ++count));
                assertTrue(other + ": the order of the table", order(screen).indexOf("妳") < order(screen).indexOf("你"));
                assertTrue("the other keyboard", order(!screen).indexOf("你") < order(!screen).indexOf("妳"));
            } finally {
                settings.edit().remove(other).commit();
            }
        }
    }

    private List<String> order(boolean screen) {
        return words(datasource.searchLd("su3", screen, true, true, datasource.newLdSearch("su3")));
    }

    /** The picks since the first start are only in ngram, also those of a word that the user added. */
    @Test(timeout = 120000)
    public void anImportWithTheLearnedWordsKeepsTheOrder() throws Exception {
        assertTrue(datasource.addRecord("phonetic", row("su3", "su", "擬")) > 0);
        SearchServer server = phonetic();
        take(server, "su3", "妳");
        waitFor(PLACES, places("@#phonetic/su3|妳|1"));
        take(server, "su3", "擬");
        waitFor(PLACES, places("@#phonetic/su3|妳|1", "@#phonetic/su3|擬|1"));
        List<String> before = first(3, "su3");
        importTable(true);
        assertEquals("before the first start", before, first(3, "su3"));
        assertTrue(DBServer.getInstance(context).runFirstStart());
        assertEquals(before, first(3, "su3"));
        assertEquals("each pick counts once", places("@#phonetic/su3|妳|1", "@#phonetic/su3|擬|1"), live(PLACES));
    }

    /** Another phone has only the file. */
    @Test(timeout = 120000)
    public void anExportHasThePicks() throws Exception {
        take(phonetic(), "su3", "妳");
        waitFor(PLACES, places("@#phonetic/su3|妳|1"));
        File zip = new File(context.getCacheDir(), "picks.limedb"), text = new File(context.getCacheDir(), "picks.lime");
        try {
            assertNotNull(DBServer.getInstance(context).exportZippedDb("phonetic", zip, null));
            List<String> all = new ArrayList<>();
            assertTrue(datasource.exportTxtTable("phonetic", text, null));
            for (String line : new String(read(new FileInputStream(text)), java.nio.charset.StandardCharsets.UTF_8).split("\n")) all.add(line.trim());
            assertTrue(all.toString(), all.contains("su3|妳|1|30"));
            DBServer.getInstance(context).importZippedDb(zip, "custom");
            assertEquals(Collections.singletonList("1"), live("SELECT score FROM custom WHERE word='妳'"));
        } finally {
            assertTrue(!zip.exists() || zip.delete());
            assertTrue(!text.exists() || text.delete());
        }
    }

    @Test(timeout = 120000)
    public void anImportWithoutTheLearnedWordsHasTheOrderOfTheFile() throws Exception {
        take(phonetic(), "su3", "妳");
        waitFor(PLACES, places("@#phonetic/su3|妳|1"));
        importTable(false);
        assertTrue(DBServer.getInstance(context).runFirstStart());
        assertEquals(Collections.emptyList(), live(PLACES));
        assertEquals(Arrays.asList("你", "妳"), first(2, "su3"));
    }

    @Test(timeout = 120000)
    public void aRemovedTableLeavesNoPicks() throws Exception {
        SearchServer server = phonetic();
        take(server, "su3", "妳");
        waitFor(PLACES, places("@#phonetic/su3|妳|1"));
        assertTrue(new org.limeime.ui.controller.ManageImController(server).removeTable("phonetic", false));
        assertEquals(Collections.emptyList(), live(PLACES));
    }

    /** A failed import changes nothing. After a good one the scores of the file count, and removal leaves no pick of the old list. */
    @Test(timeout = 180000)
    public void importAndRemovalKeepTheRulesOfTheLearning() throws Exception {
        SearchServer server = phonetic();
        take(server, "su3", "妳");
        take(server, "su3cl4", "你號");
        server.endLdInput();
        waitForUses("你號", 1);
        List<String> learning = live(LEARNING), scores = live(SCORES);
        String phrase = "SELECT word FROM ngram WHERE context='' AND userscore>0 AND word='你號'";
        String waits = "SELECT key FROM lime_core WHERE key LIKE 'lime_forget/%'", decisions = "SELECT name||'|'||removed FROM table_decision";

        datasource.whileClosed(live -> change(live, "CREATE TABLE IF NOT EXISTS lime_core(key TEXT PRIMARY KEY, value TEXT)",
                "CREATE TRIGGER stop_forget BEFORE INSERT ON lime_core WHEN new.key='lime_forgotten/phonetic' BEGIN SELECT RAISE(ABORT,'stop'); END"));
        try {
            importTable(false);
            fail("the trigger stops the import");
        } catch (RuntimeException expected) {
            // Nothing changed.
        }
        assertEquals(learning, live(LEARNING));
        assertEquals(scores, live(SCORES));
        datasource.whileClosed(live -> change(live, "DROP TRIGGER stop_forget"));

        importTable(false, "UPDATE phonetic SET score=5 WHERE word='妳'");
        assertTrue(DBServer.getInstance(context).runFirstStart());
        assertEquals(Collections.singletonList("@#phonetic/su3|妳|5"), live(PLACES));
        assertEquals(Collections.singletonList("你號"), live(phrase));
        assertEquals(Collections.singletonList("phonetic|0"), live(decisions));

        assertTrue(new org.limeime.ui.controller.ManageImController(server).removeTable("phonetic", false));
        assertEquals(Collections.emptyList(), live(PLACES));
        assertEquals(Collections.emptyList(), live(waits));
        assertEquals(Collections.singletonList("phonetic|1"), live(decisions));
        assertEquals(Collections.singletonList("你號"), live(phrase));

        importTable(false);
        assertTrue(DBServer.getInstance(context).runFirstStart());
        assertEquals(Collections.emptyList(), live(PLACES));
        assertEquals(Collections.singletonList("你號"), live(phrase));
        assertEquals(Collections.singletonList("phonetic|0"), live(decisions));
    }

    @Test(timeout = 120000)
    public void aChangedRecordKeepsItsPicks() throws Exception {
        SearchServer server = phonetic();
        take(server, "su3", "妳");
        waitFor(PLACES, places("@#phonetic/su3|妳|1"));
        org.limeime.ui.controller.ManageImController page = new org.limeime.ui.controller.ManageImController(server);
        page.updateRecord("phonetic", server.getRecords("phonetic", "妳", false, 0, 0).get(0), "su3", "妮");
        assertEquals(places("@#phonetic/su3|妮|1"), live(PLACES));
        page.updateRecord("phonetic", server.getRecords("phonetic", "妮", false, 0, 0).get(0), "su4", "妮");
        assertEquals(places("@#phonetic/su4|妮|1"), live(PLACES));
    }

    /** The page saves in the main thread, and lime_learning_move must not run there. The list is read again after the move. */
    @Test(timeout = 120000)
    public void theMainThreadDoesNotMoveThePicks() throws Exception {
        take(phonetic(), "su3", "妳");
        waitFor(PLACES, places("@#phonetic/su3|妳|1"));
        List<String> events = Collections.synchronizedList(new ArrayList<>());
        SearchServer server = new SearchServer(context) {
            @Override
            public boolean movePicks(String table, String oldCode, String oldWord, String code, String word) {
                boolean done = super.movePicks(table, oldCode, oldWord, code, word);
                events.add(android.os.Looper.myLooper() == android.os.Looper.getMainLooper() ? "moved in the main thread" : "moved");
                return done;
            }
        };
        org.limeime.ui.controller.ManageImController page = new org.limeime.ui.controller.ManageImController(server);
        page.setManageImView((org.limeime.ui.view.ManageImView) java.lang.reflect.Proxy.newProxyInstance(getClass().getClassLoader(),
                new Class<?>[]{org.limeime.ui.view.ManageImView.class}, (view, method, arguments) -> {
                    events.add(method.getName());
                    return null;
                }));
        org.limeime.data.Record old = server.getRecords("phonetic", "妳", false, 0, 0).get(0);
        InstrumentationRegistry.getInstrumentation().runOnMainSync(() -> page.updateRecord("phonetic", old, "su3", "妮"));
        waitFor(PLACES, places("@#phonetic/su3|妮|1"));
        assertEquals(Arrays.asList("moved", "refreshRecordList"), events);
    }

    /** The import of a text file has its own transaction. The saved copy of the learned words goes too. */
    @Test(timeout = 120000)
    public void aTextImportWithoutTheLearnedWordsLeavesNoPicks() throws Exception {
        take(phonetic(), "su3", "妳");
        waitFor(PLACES, places("@#phonetic/su3|妳|1"));
        datasource.backupUserRecords("phonetic");
        File file = new File(context.getCacheDir(), "table.cin");
        for (boolean keepLearned : new boolean[]{true, false}) {
            write("%gen_inp\n%ename test\n%cname 注音\n%chardef begin\nsu3 你\nsu3 妳\n%chardef end\n".getBytes(java.nio.charset.StandardCharsets.UTF_8), file);
            datasource.setFilename(file);
            java.util.concurrent.CountDownLatch end = new java.util.concurrent.CountDownLatch(1);
            datasource.importTxtTable("phonetic", keepLearned, new org.limeime.global.LIMEProgressListener() {
                @Override
                public void onProgress(long done, long all, String status) {
                }

                @Override
                public void onPostExecute(boolean success, String status, int code) {
                    end.countDown();
                }
            });
            assertTrue(end.await(30, java.util.concurrent.TimeUnit.SECONDS));
            assertTrue(DBServer.getInstance(context).runFirstStart());
            assertEquals(keepLearned ? places("@#phonetic/su3|妳|1") : Collections.emptyList(), live(PLACES));
        }
        assertEquals(Collections.emptyList(), live("SELECT name FROM sqlite_master WHERE name='phonetic_user'"));
        assertTrue(file.delete());
    }

    /** The made-up table as a file, without a pick */
    private void importTable(boolean keepLearned, String... changes) {
        File file = new File(context.getCacheDir(), "table.db");
        SQLiteDatabase.deleteDatabase(file);
        try {
            try (SQLiteDatabase db = SQLiteDatabase.openOrCreateDatabase(file, null)) {
                db.execSQL("CREATE TABLE phonetic(_id INTEGER PRIMARY KEY AUTOINCREMENT,code TEXT,code3r TEXT,word TEXT,score INTEGER,basescore INTEGER)");
                db.execSQL("INSERT INTO phonetic(code,code3r,word,score,basescore) VALUES " + ROWS);
                db.execSQL("UPDATE phonetic SET score=0");
                for (String change : changes) db.execSQL(change);
                db.execSQL("CREATE TABLE im(code TEXT,title TEXT,desc TEXT,keyboard TEXT,disable TEXT,selkey TEXT,endkey TEXT,spacestyle TEXT)");
                db.setVersion(105);
            }
            datasource.importTable(file, "phonetic", keepLearned);
        } finally {
            SQLiteDatabase.deleteDatabase(file);
        }
    }

    // The order of v0.3.1

    /**
     * Order rule A: with a typed tone, the first character of the table stays first, and the characters that start the first phrases
     * follow it. The examples have this order in the field "core".
     */
    @Test(timeout = 60000)
    public void aUsedPhraseAndItsCharacterMoveUp() {
        addPhrasesWithOneStart();
        for (String keys : new String[]{"56j4", "56j4 ", "56j", "56 j4"}) {
            assertEquals(keys, Arrays.asList("植物", "職務", "直", "植", "職"), words(search(keys)).subList(0, 5));
        }
        SearchServer server = new SearchServer(context);
        server.setTableName(LIME.DB_TABLE_PHONETIC, true, true);
        server.learnRelatedPhraseAndUpdateScore(find(search("56j4"), "職務")); // as each way to take a candidate
        waitForScore("職務", 1);
        assertEquals(Arrays.asList("職務", "植物", "直", "職", "植"), words(search("56j4")).subList(0, 5));
        assertEquals("without a tone, the characters keep the order of the table", Arrays.asList("直", "值", "職", "植"),
                singles(search("5j"), "直值職植"));
    }

    /** Issue 450: without 智慧組詞, a space that says nothing changes nothing, as in LIME 6.1.39. */
    @Test(timeout = 60000)
    public void withoutPhrasesASpaceThatSaysNothingChangesNothing() {
        addPhrasesWithOneStart();
        assertEquals(Arrays.asList("植物", "職務", "植", "職", "直"), first(5, "56 j4"));
        assertEquals(words(searchWithoutBuild("sucl")), words(searchWithoutBuild("sucl ")));
        assertEquals("with the space", 5, find(searchWithoutBuild("56 j4"), "植物").getFound().keys);
    }

    private void addPhrasesWithOneStart() {
        String[] characters = {"直", "值", "職", "植"};
        for (int i = 0; i < characters.length; i++) addRow("56", "5", characters[i], 90 - i);
        addRow("j4", "j", "物", 50);
        addRow("j4", "j", "務", 40);
        addRow("5j", "5j", "植物", 2);
        addRow("5j", "5j", "職務", 1);
    }

    private void addRow(String code, String toneless, String word, int base) {
        android.content.ContentValues row = row(code, toneless, word);
        row.put("basescore", base);
        assertTrue(word, datasource.addRecord("phonetic", row) > 0);
    }

    /** The learning has its own thread. */
    private void waitForScore(String word, int score) {
        int found = -1;
        for (long end = SystemClock.elapsedRealtime() + 10_000; found != score && SystemClock.elapsedRealtime() < end; SystemClock.sleep(50)) {
            found = datasource.getMappingByWord(word, "phonetic").get(0).getScore();
        }
        assertEquals(word, score, found);
    }

    /** Order rule B: a phrase that the table has can be first before all keys of its last syllable are there. */
    @Test(timeout = 60000)
    public void anUnfinishedPhraseOfTheTableIsFirst() throws Exception {
        assertEquals(Arrays.asList("你好", "你"), first(2, "su3c"));
        SearchServer server = new SearchServer(context);
        server.setTableName(LIME.DB_TABLE_PHONETIC, true, true);
        Mapping pick = server.getMappingByCode("su3c", true, false).get(1);
        assertEquals("你好", pick.getWord());
        assertTrue("the keyboard selects it", pick.isPartialMatchToCodeRecord());
        assertEquals("a pick takes all keys", 4, server.getRealCodeLength(pick, "su3c"));
    }

    /** A typed tone ends the syllable. So no phrase is unfinished after it, and a Space has nothing to do. */
    @Test(timeout = 60000)
    public void aSpaceAfterATypedToneChangesNothing() {
        addRow("2u4", "2u", "地", 50);
        addRow("2u6", "2u", "提", 40);
        for (String keys : new String[]{"su3", "su3cl3", "su3c4", "2u4", "2u7", "su32u7"}) {
            List<String> words = words(search(keys));
            assertFalse(keys, words.isEmpty());
            assertEquals(keys, words, words(search(keys + " ")));
        }
        assertNull("好 has another tone", find(search("su3c4"), "你好"));
        assertNotNull(find(search("su3c"), "你好"));
    }

    private static List<String> words(List<Mapping> list) {
        List<String> words = new ArrayList<>();
        if (list != null) for (Mapping mapping : list) words.add(mapping.getWord());
        return words;
    }

    private static List<String> singles(List<Mapping> list, String wanted) {
        List<String> words = words(list);
        words.removeIf(word -> word.length() != 1 || !wanted.contains(word));
        return words;
    }

    private List<String> first(int count, String keys) {
        List<String> words = words(searchWithoutBuild(keys));
        return words.subList(0, Math.min(count, words.size()));
    }

    private List<Mapping> searchWithoutBuild(String keys) {
        return datasource.searchLd(keys, true, false, true, datasource.newLdSearch(keys));
    }

    private static void write(byte[] content, File target) throws IOException {
        try (FileOutputStream output = new FileOutputStream(target)) {
            output.write(content);
        }
    }

    @Test(timeout = 60000)
    public void afterAnImportTheSearchGoesOnBeforeTheFirstStart() throws Exception {
        assertNotNull(search("sucl"));
        datasource.whileClosed(live -> change(live, FORGET_FIRST_START));
        datasource.addRecord("phonetic", row("su3", "su", "擬"));
        assertNotNull(search("sucl"));
        assertNotNull(find(search("su3"), "擬"));
        assertTrue(DBServer.getInstance(context).runFirstStart());
        assertNotNull(search("sucl"));
    }

    // The time and the memory

    /**
     * It types whole sentences, key by key, into the real 注音連打 table. It checks nothing but that there
     * is a list for each key. The last input has 200 keys, and lime-core ignores all later ones. The memory and the time mean something
     * only with the real model: put it beside lime.db as ld_measure_model.db.
     */
    @Test(timeout = 600000)
    public void timeOfALongInput() throws Exception {
        String[] sentences = {"今天天氣很好我們去公園散步", "台灣的夏天又熱又潮濕", "公司決定下個月搬到新的辦公室"};
        File table = new File(context.getCacheDir(), "ld-long.db"), real = context.getDatabasePath("ld_measure_model.db");
        LdExamples.unzipDictionary("phoneticcomplete.zip", table);
        Log.i("LdSearchTime", (real.exists() ? "with the real model" : "with a made-up model") + ", " + android.os.Build.MODEL
                + ", " + Runtime.getRuntime().availableProcessors() + " processors");
        File whole = new File(context.getCacheDir(), "ld-whole.db");
        datasource.whileClosed(live -> join(real.exists() ? real : live, table, whole));
        try (SQLiteDatabase db = SQLiteDatabase.openDatabase(table.getPath(), null, SQLiteDatabase.OPEN_READWRITE)) {
            for (boolean tones : new boolean[]{false, true}) {
                List<String> inputs = new ArrayList<>();
                for (String sentence : sentences) inputs.add(keys(db, sentence, tones));
                StringBuilder all = new StringBuilder();
                while (all.length() < 200) all.append(String.join("", inputs));
                inputs.add(all.substring(0, 200));
                for (String input : inputs) {
                    for (boolean quick : new boolean[]{false, true}) timeOfInput(whole, input, tones, quick);
                }
            }
        } finally {
            SQLiteDatabase.deleteDatabase(whole);
            SQLiteDatabase.deleteDatabase(table);
        }
    }

    /**
     * The first keys of 1,000 phrases of the real table, with and without 快拼, and with 10,000 learned phrases. LIME7.md. Without the real model with the index, the log says so, and the numbers are no answer.
     */
    @Test(timeout = 600000)
    public void timeOfShortCodes() throws Exception {
        File table = new File(context.getCacheDir(), "ld-short.db"), many = new File(context.getCacheDir(), "ld-many.db");
        File real = context.getDatabasePath("ld_measure_model.db"), few = new File(context.getCacheDir(), "ld-few.db");
        LdExamples.unzipDictionary("phoneticcomplete.zip", table);
        Log.i("LdSearchTime", (real.exists() ? "with the real model" : "with a made-up model") + ", " + android.os.Build.MODEL);
        datasource.whileClosed(live -> {
            for (File copy : new File[]{few, many}) join(real.exists() ? real : live, table, copy);
        });
        try (SQLiteDatabase db = SQLiteDatabase.openDatabase(table.getPath(), null, SQLiteDatabase.OPEN_READWRITE)) {
            db.execSQL("CREATE INDEX IF NOT EXISTS phonetic_idx_code3r ON phonetic(code3r)");
            List<String> codes = column(db, "SELECT DISTINCT code FROM phonetic WHERE length(word) BETWEEN 2 AND 4 AND length(code)=length(word)"
                    + " AND code NOT GLOB '*[3467 ]*' ORDER BY code LIMIT 1000");
            List<String> phrases = column(db, "SELECT DISTINCT word FROM phonetic WHERE length(word) BETWEEN 2 AND 4 ORDER BY word LIMIT 10000");
            assertFalse(codes.isEmpty());
            try (SQLiteDatabase learned = SQLiteDatabase.openDatabase(many.getPath(), null, SQLiteDatabase.OPEN_READWRITE)) {
                learned.beginTransaction();
                for (String phrase : phrases) {
                    learned.execSQL("INSERT OR IGNORE INTO ngram(context,word,userscore) VALUES('',?,1)", new Object[]{phrase});
                }
                learned.setTransactionSuccessful();
                learned.endTransaction();
            }
            for (File file : new File[]{few, many}) {
                for (boolean quick : new boolean[]{false, true}) {
                    long before = memory();
                    LimeLd session = session(file, LIME.DB_TABLE_PHONETIC, quick);
                    try {
                        long[] times = new long[codes.size()];
                        for (int i = 0; i < times.length; i++) {
                            long start = System.nanoTime();
                            session.search(codes.get(i));
                            times[i] = System.nanoTime() - start;
                        }
                        long first = times[0], full = memory();
                        Arrays.sort(times);
                        Log.i("LdSearchTime", String.format("快拼 state %d, %s learned phrases, %d codes: first search %.2f ms, middle %.2f, 95%% %.2f, slowest %.2f ms; memory %d KB",
                                session.quick, file == few ? "few" : String.valueOf(phrases.size()), times.length, first / 1e6, times[times.length / 2] / 1e6,
                                times[times.length * 95 / 100] / 1e6, times[times.length - 1] / 1e6, (full - before) / 1024));
                    } finally {
                        session.close();
                    }
                }
            }
        } finally {
            SQLiteDatabase.deleteDatabase(table);
            SQLiteDatabase.deleteDatabase(many);
            SQLiteDatabase.deleteDatabase(few);
        }
    }

    /** One file with the model and this table, as lime.db has them */
    private static void join(File model, File table, File target) throws IOException {
        write(read(new FileInputStream(model)), target);
        change(target, "DROP TABLE IF EXISTS phonetic", "ATTACH '" + table.getPath() + "' AS t", "CREATE TABLE phonetic AS SELECT * FROM t.phonetic",
                "CREATE INDEX phonetic_code ON phonetic(code)", "CREATE INDEX phonetic_idx_code3r ON phonetic(code3r)");
    }

    private static List<String> column(SQLiteDatabase db, String query) {
        List<String> values = new ArrayList<>();
        try (android.database.Cursor row = db.rawQuery(query, null)) {
            while (row.moveToNext()) values.add(row.getString(0));
        }
        return values;
    }

    private static void timeOfInput(File file, String input, boolean tones, boolean quick) throws Exception {
        long before = memory();
        LimeLd session = session(file, LIME.DB_TABLE_PHONETIC, quick);
        try {
            long[] times = new long[input.length()];
            int slowest = 0;
            for (int i = 0; i < times.length; i++) {
                long start = System.nanoTime();
                List<LimeLd.Found> found = session.search(input.substring(0, i + 1));
                times[i] = System.nanoTime() - start;
                assertFalse(found.isEmpty());
                if (times[i] > times[slowest]) slowest = i;
            }
            long full = memory();
            session.tableChanged();
            long start = System.nanoTime();
            session.search(input);
            long again = System.nanoTime() - start;
            session.freeMemory();
            log(input.length() + " keys " + (tones ? "with" : "without") + " tones, 快拼 state " + session.quick + ", slowest at key " + (slowest + 1), times);
            Log.i("LdSearchTime", String.format("  all keys again %.2f ms; memory %d KB, after the end of the input %d KB",
                    again / 1e6, (full - before) / 1024, (memory() - before) / 1024));
        } finally {
            session.close();
        }
    }

    /** The most frequent reading of each character, as the user types it. The first tone is a Space. */
    private static String keys(SQLiteDatabase db, String sentence, boolean tones) {
        StringBuilder keys = new StringBuilder();
        for (String word : sentence.split("(?!^)")) {
            try (android.database.Cursor row = db.rawQuery("SELECT code FROM phonetic WHERE word=? AND code<>'' ORDER BY basescore DESC, _id LIMIT 1", new String[]{word})) {
                assertTrue(word, row.moveToFirst());
                String bare = row.getString(0).replaceAll("[3467 ]", "");
                keys.append(tones ? bare.equals(row.getString(0).trim()) ? bare + " " : row.getString(0) : bare);
            }
        }
        return keys.toString();
    }

    /** The memory of C and Rust, without the files that SQLite maps. */
    private static long memory() {
        return Debug.getNativeHeapAllocatedSize();
    }

    private static void log(String what, long[] times) {
        Arrays.sort(times);
        Log.i("LdSearchTime", String.format("%s: middle %.2f ms, slowest %.2f ms", what, times[times.length / 2] / 1e6, times[times.length - 1] / 1e6));
    }

    // Helpers

    private static Context context() {
        return InstrumentationRegistry.getInstrumentation().getTargetContext();
    }

    static File live() {
        return context().getDatabasePath(LIME.DATABASE_NAME);
    }

    private static final String ROWS = "('su3','su','妳',0,30),('su3','su','你',0,50),('su6','su','尼',2,0),"
            + "('cl3','cl','好',0,40),('cl4','cl','號',0,20),('ru2','ru','𠮷',0,0),('su3cl3','sucl','你好',3,0)";

    // Predictions from an unfinished last code

    private static final String[][] GO_WHERE = {{"dayi", "f;o"}, {"phonetic", "fm4s"}, {"phonetic", "fms"}, {"cj", "gir"}, {"array", "rx;"}};

    /** 去哪 while 哪 has only its first keys, with real codes. Backspace gives the same list again. */
    @Test(timeout = 60000)
    public void everyInputMethodPredictsFromAnUnfinishedLastCode() throws Exception {
        addGoWhere();
        SearchServer server = phonetic();
        for (String[] one : GO_WHERE) {
            String table = one[0], keys = one[1];
            datasource.setTableName(table);
            List<Mapping> list = search(keys);
            Mapping found = find(list, "去哪");
            assertNotNull(keys, found);
            assertNotEquals(keys, 0, found.getFound().flags & LimeLd.UNFINISHED);
            assertEquals(keys, keys.length(), found.getFound().keys);
            assertEquals("the user did not type all keys of 哪: " + keys, "", found.getReadings()[1]);
            if (!"phonetic".equals(table)) assertEquals(keys, "", LimeDB.typedUnits(found).get(1).key); // 注音 completes a started syllable.
            assertFalse(keys, search(keys.substring(0, keys.length() - 1)).isEmpty());
            assertEquals("Backspace and again: " + keys, words(list), words(search(keys)));
        }
    }

    /** A pick counts the phrase, and no row of a table. Each other input method then knows it. */
    @Test(timeout = 90000)
    public void aPickOfAPredictionIsLearnedForEveryInputMethod() throws Exception {
        addGoWhere();
        addGoThere();
        SearchServer server = phonetic();
        Set<String> before = learned();
        // lime-core has only the model for the first pick, so LIME counts its first character, as for each phrase that LIME 6 built.
        String start = "@#dayi/f;|去";
        int count = 0;
        for (String[] one : GO_WHERE) {
            server.setTableName(one[0], true, true);
            datasource.setTableName(one[0]);
            // The first result only confirms the order, so lime-core does not count it.
            count += "去哪".equals(search(one[1]).get(0).getWord()) ? 0 : 1;
            pickAsTheKeyboard(server, one[1], "去哪");
            waitForUses("去哪", count);
            Set<String> expected = new HashSet<>(before);
            expected.add(start);
            expected.add("|去哪");
            assertEquals("no place for 去哪: " + one[1], expected, learned());
        }
        datasource.setTableName("cj");
        assertNotEquals(0, find(search("gir"), "去哪").getFound().sources & LimeLd.LEARNED);
    }

    /** The table has the word with another code. This row is not the prediction, so its place does not count. */
    @Test(timeout = 90000)
    public void aPredictionNeverCountsAPlaceOfAnotherRow() throws Exception {
        addGoWhere();
        addRow("dayi", "zz", "去哪");
        addGoThere();
        SearchServer server = phonetic();
        server.setTableName("dayi", true, true);
        datasource.setTableName("dayi");
        Set<String> expected = learned();
        int count = 0;
        for (int pick = 0; pick < 3; pick++) {
            // The first result only confirms the order, so lime-core does not count it.
            count += "去哪".equals(search("f;o").get(0).getWord()) ? 0 : 1;
            pickAsTheKeyboard(server, "f;o", "去哪");
            waitForUses("去哪", count);
        }
        expected.add("@#dayi/f;|去");
        expected.add("|去哪");
        assertEquals(expected, learned());
    }

    /** 去那 comes before 去哪, so that a pick of 去哪 is no pick of the first result. */
    private void addGoThere() throws Exception {
        datasource.whileClosed(live -> change(live, "INSERT INTO ngram(context,word,basescore) VALUES('','那',-2.5),('','去那',-1)"));
        addRow("dayi", "obp", "那");
    }

    /** The words of the model, and the rows of each table. */
    private void addGoWhere() throws Exception {
        datasource.whileClosed(live -> change(live, "INSERT INTO ngram(context,word,basescore) VALUES('','去',-2.3),('','哪',-3.2),('','去哪',-3.4)"));
        for (String[] one : new String[][]{{"dayi", "f;", "去"}, {"dayi", "obp", "哪"}, {"cj", "gi", "去"}, {"cj", "rsql", "哪"},
                {"array", "rx", "去"}, {"array", ";g", "哪"}, {"phonetic", "fm4", "去"}, {"phonetic", "s83", "哪"}}) addRow(one[0], one[1], one[2]);
    }

    private void addRow(String table, String code, String word) {
        android.content.ContentValues row = row(code, code.substring(0, code.length() - 1), word);
        if (!"phonetic".equals(table)) row.remove("code3r");
        datasource.addRecord(table, row);
        assertFalse(table + code, datasource.getMappingByWord(word, table).isEmpty());
    }

    /** The commit and the learning of the keyboard, and the end of the input. */
    private void pickAsTheKeyboard(SearchServer server, String keys, String word) throws Exception {
        Mapping picked = find(search(keys), word);
        assertNotNull(keys, picked);
        server.commit(picked, true, false, () -> { });
        server.learnRelatedPhraseAndUpdateScore(picked);
        server.endLdInput();
        server.postFinishInput();
    }

    /** All that the user taught, as {@code context|word}: a phrase has no context, and a place in a list has one. */
    private Set<String> learned() throws Exception {
        SystemClock.sleep(500); // The place comes on the thread of the learning.
        Set<String> learned = new HashSet<>();
        try (SQLiteDatabase db = SQLiteDatabase.openDatabase(live().getPath(), null, SQLiteDatabase.OPEN_READWRITE | SQLiteDatabase.WAL_WITH_ONE_CONNECTION);
             android.database.Cursor row = db.rawQuery("SELECT context||'|'||word FROM ngram WHERE userscore>0", null)) {
            while (row.moveToNext()) learned.add(row.getString(0));
        }
        return learned;
    }

    private static void fill(SQLiteDatabase db) {
        db.execSQL("INSERT INTO phonetic(code,code3r,word,score,basescore) VALUES " + ROWS);
    }

    /** As the real one: a complete file without a WAL */
    private static void makeModel(File file) {
        try (SQLiteDatabase db = SQLiteDatabase.openOrCreateDatabase(file, null)) {
            addModel(db);
            // 智慧組詞 joins characters only if the model has the pair.
            db.execSQL("INSERT INTO ngram(context,word,basescore) VALUES('你','號',-4),('妳','號',-4)");
            db.setVersion(105);
        }
    }

    public static void addModel(SQLiteDatabase db) {
        db.execSQL("CREATE TABLE ngram(context TEXT NOT NULL,word TEXT NOT NULL,basescore REAL,userscore INTEGER NOT NULL DEFAULT 0,"
                + "customorder INTEGER,PRIMARY KEY(context,word)) WITHOUT ROWID");
        db.execSQL("CREATE INDEX imported ON ngram(customorder) WHERE customorder IS NOT NULL");
        db.execSQL("CREATE TABLE metadata(key TEXT PRIMARY KEY,value TEXT)");
        db.execSQL("INSERT INTO metadata VALUES('model','3'),('ngram_schema','3'),('ngram_data','1')");
        db.execSQL("INSERT INTO ngram(context,word,basescore) VALUES('','你',-2.2),('','妳',-3.1),('','尼',-4),('','好',-2.5),('','號',-3.5),"
                + "('','你好',-3.7)");
    }

    private static android.content.ContentValues row(String code, String toneless, String word) {
        android.content.ContentValues row = new android.content.ContentValues();
        row.put("code", code);
        row.put("code3r", toneless);
        row.put("word", word);
        row.put("score", 0);
        row.put("basescore", 1);
        return row;
    }

    private List<Mapping> search(String keys) {
        return datasource.searchLd(keys, true, true, true, datasource.newLdSearch(keys));
    }

    private void assertNullAtOnce() {
        long start = SystemClock.elapsedRealtime();
        assertNull(search("sucl"));
        long time = SystemClock.elapsedRealtime() - start;
        assertTrue(time + " ms", time < 1000);
    }

    private static Mapping find(List<Mapping> list, String word) {
        if (list != null) for (Mapping mapping : list) if (word.equals(mapping.getWord())) return mapping;
        return null;
    }

    /** A copy of lime.db in a file, or null. The database holds the model, so it is too large for a byte array. */
    static File saveLive(File live) throws IOException {
        if (!live.exists()) return null;
        File copy = File.createTempFile("saved-lime", ".db", context().getCacheDir());
        copy(live, copy);
        return copy;
    }

    static void putLiveBack(File saved) throws IOException {
        LimeDB datasource = DBServer.getInstance(context()).datasource;
        datasource.whileClosed(live -> {
            for (String suffix : new String[]{"", "-journal", "-wal", "-shm"}) {
                File old = new File(live.getPath() + suffix);
                if (old.exists()) assertTrue(old.delete());
            }
            if (saved != null) copy(saved, live);
        });
        if (saved != null) assertTrue(saved.delete());
        datasource.ensureCurrentDatabase();
        SearchServer.resetCache(true);
    }

    private static void copy(File from, File to) throws IOException {
        try (InputStream input = new FileInputStream(from); FileOutputStream output = new FileOutputStream(to)) {
            byte[] buffer = new byte[65536];
            for (int count; (count = input.read(buffer)) != -1; ) output.write(buffer, 0, count);
        }
    }

    static void replaceLive(byte[] content) throws IOException {
        LimeDB datasource = DBServer.getInstance(context()).datasource;
        datasource.whileClosed(live -> {
            for (String suffix : new String[]{"", "-journal", "-wal", "-shm"}) {
                File old = new File(live.getPath() + suffix);
                if (old.exists()) assertTrue(old.delete());
            }
            if (content == null) return;
            try (FileOutputStream output = new FileOutputStream(live)) {
                output.write(content);
            }
        });
        datasource.ensureCurrentDatabase();
        SearchServer.resetCache(true);
    }

    static byte[] read(InputStream input) throws IOException {
        try (InputStream in = input) {
            ByteArrayOutputStream output = new ByteArrayOutputStream();
            byte[] buffer = new byte[65536];
            for (int count; (count = in.read(buffer)) != -1; ) output.write(buffer, 0, count);
            return output.toByteArray();
        }
    }
}

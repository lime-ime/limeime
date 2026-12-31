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

import androidx.preference.PreferenceManager;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.limeime.data.Mapping;
import org.limeime.limedb.LimeDB;

import java.lang.reflect.Field;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import java.util.concurrent.Callable;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;

/**
 * Bugs 5 to 7 and 16 to 21 and table ownership of learned phrases, through the real search calls and the
 * real finish worker. Workers are coordinated with latches. See docs/LDQP_REGRESSION_GATE.md.
 */
@RunWith(AndroidJUnit4.class)
public class LDQPRegressionTest {
    private Context context;
    private SearchServer server;
    private TestDB db;
    private LimeDB originalDB;
    private Map<String, ?> savedPreferences;
    private Thread.UncaughtExceptionHandler originalHandler;
    private final AtomicReference<Throwable> workerError = new AtomicReference<>();

    /** Serves fixed rows and records writes. A pause point makes thread order deterministic. */
    private static class TestDB extends LimeDB {
        final Map<String, List<Mapping>> rows = new ConcurrentHashMap<>();
        final List<String> writes = Collections.synchronizedList(new ArrayList<>());
        final List<String> related = Collections.synchronizedList(new ArrayList<>());
        volatile int relatedScore = 21;
        volatile CountDownLatch expectedWrites = new CountDownLatch(0);
        volatile CountDownLatch entered;
        volatile CountDownLatch release;
        /** Runs once, after the next lookup of the test has read its rows and before it returns them. */
        volatile Runnable afterRead;
        /** LIME also searches in the background. Those lookups must not use up {@link #afterRead}. */
        volatile Thread test;
        /** Runs once, between the table switch of the database and the one of the search server. */
        volatile Runnable afterTableSwitch;
        final List<String> scored = Collections.synchronizedList(new ArrayList<>());

        TestDB(Context context) { super(context); }

        @Override public List<Mapping> getMappingByWord(String word, String table) {
            List<Mapping> found = rows.get(table + "=" + word);
            return found == null ? new ArrayList<>() : found;
        }

        @Override public void setTableName(String table) {
            super.setTableName(table);
            Runnable hook = afterTableSwitch;
            afterTableSwitch = null;
            if (hook != null) hook.run();
        }

        @Override public void addScore(Mapping mapping, String table) {
            scored.add(table + " " + mapping.getWord());
        }

        @Override public Mapping isRelatedPhraseExist(String pword, String cword) { return null; }

        @Override public String preProcessingRemappingCode(String code) { return code; }

        @Override public int addOrUpdateRelatedPhraseRecord(String pword, String cword) {
            CountDownLatch pause = release;
            if (pause != null) {
                entered.countDown();
                try {
                    assertTrue(pause.await(5, TimeUnit.SECONDS));
                } catch (InterruptedException e) {
                    throw new AssertionError(e);
                }
            }
            related.add(pword + cword);
            return relatedScore;
        }

        @Override public void addOrUpdateMappingRecord(String code, String word) {
            addOrUpdateMappingRecord(getTableName(), code, word, -1);
        }

        @Override public void addOrUpdateMappingRecord(String table, String code, String word, int score) {
            writes.add(table + " " + code + " " + word);
            expectedWrites.countDown();
        }

        @Override public void learnLdPhrases(List<String> phrases, boolean picked) {
            for (String word : phrases) {
                writes.add("ngram " + word);
                expectedWrites.countDown();
            }
        }
    }

    @Before
    public void setUp() throws Exception {
        context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        SharedPreferences prefs = PreferenceManager.getDefaultSharedPreferences(context);
        savedPreferences = prefs.getAll();
        assertTrue(prefs.edit().putString("phonetic_keyboard_type", "phonetic").putBoolean("smart_chinese_input", true)
                .putBoolean("learn_phrase", true).putBoolean("candidate_suggestion", true).commit());
        originalHandler = Thread.getDefaultUncaughtExceptionHandler();
        Thread.setDefaultUncaughtExceptionHandler((thread, error) -> workerError.set(error));
        server = new SearchServer(context);
        originalDB = (LimeDB) field("dbadapter").get(null);
        db = new TestDB(context);
        field("dbadapter").set(null, db);
        server.initialCache();
        server.setTableName("cj", false, false);
        server.setTableName("phonetic", false, false);
        clearSession();
    }

    @After
    public void tearDown() throws Exception {
        try {
            assertNull("learning worker failed", workerError.get());
        } finally {
            Thread.setDefaultUncaughtExceptionHandler(originalHandler);
            clearSession();
            server.initialCache();
            field("dbadapter").set(null, originalDB);
            SharedPreferences.Editor editor = PreferenceManager.getDefaultSharedPreferences(context).edit();
            for (String key : new String[]{"smart_chinese_input", "learn_phrase", "candidate_suggestion"}) {
                if (savedPreferences.containsKey(key)) editor.putBoolean(key, (Boolean) savedPreferences.get(key));
                else editor.remove(key);
            }
            String type = (String) savedPreferences.get("phonetic_keyboard_type");
            if (type == null) editor.remove("phonetic_keyboard_type");
            else editor.putString("phonetic_keyboard_type", type);
            assertTrue(editor.commit());
        }
    }

    /** Bugs 5, 6 and 7: an incomplete lookup saves nothing for its phrase and does not stop the next one. */
    @Test(timeout = 20000)
    public void bugs5to7_incompleteLookupSkipsOnlyItsPhrase() throws Exception {
        Mapping ni = row("你", "su3", 100);
        Mapping hao = row("好", "cl3", 100);
        db.rows.put("phonetic=好", Collections.singletonList(hao));
        for (String code : new String[]{null, ""}) { // A missing row, then a row with an empty code.
            if (code != null) db.rows.put("phonetic=天", Collections.singletonList(row("天", code, 100)));
            for (Mapping bad : new Mapping[]{row("天", "", 100), row("好天", "clwu0", 100)}) {
                for (boolean first : new boolean[]{true, false}) {
                    if (first) phrase(bad, ni);
                    else phrase(ni, bad);
                    phrase(ni, hao);
                    finishAndExpect("ngram 你好");
                }
            }
        }
    }

    /** Bug 17: a null code must not stop the worker of the real end of input. */
    @Test(timeout = 10000)
    public void bug17_finishWorkerSkipsNullCodeAndLearnsNext() throws Exception {
        phrase(row("你", null, 100), row("好", "cl3", 100));
        phrase(row("天", null, 100), row("好天", null, 100));
        phrase(row("你", "su3", 100), row("好", "cl3", 100));
        // 你 with a null code can be looked up. 天 cannot, so only its phrase is skipped.
        db.rows.put("phonetic=你", Collections.singletonList(row("你", "su3", 100)));
        finishAndExpect("ngram 你好", "ngram 你好");
    }

    /** Bug 20: the worker of the last input must not touch the phrase that the user picks now. */
    @Test(timeout = 15000)
    public void bug20_workerLeavesNextPhraseAlone() throws Exception {
        db.entered = new CountDownLatch(1);
        db.release = new CountDownLatch(1);
        List<Mapping> scores = scoreList();
        scores.add(row("你", "su3", 100));
        scores.add(row("好", "cl3", 100));
        db.expectedWrites = new CountDownLatch(2);
        server.postFinishInput();
        assertTrue("worker did not start", db.entered.await(5, TimeUnit.SECONDS));
        // The next input starts, and finishes one phrase, while the worker is in its related-pair write.
        phrase(row("天", "wu0", 100), row("晚", "j03", 100));
        server.addLDPhrase(row("女", "sm3", 100), false);
        db.release.countDown();
        assertTrue("first worker", db.expectedWrites.await(5, TimeUnit.SECONDS));
        awaitWorkers();
        assertEquals(Arrays.asList("ngram 你好", "ngram 你好"), new ArrayList<>(db.writes));
        db.release = null;
        db.writes.clear();
        server.addLDPhrase(row("孩", "c96", 100), true);
        finishAndExpect("ngram 天晚", "ngram 女孩");
    }

    /** Bug 21: the type check of the second word reads the second word. */
    @Test(timeout = 10000)
    public void bug21_typedCodeIsNoSecondWord() throws Exception {
        Mapping front = row("你", "su3", 100);
        front.setRelatedPhraseRecord();
        Mapping typed = row("cl", "cl", 0);
        typed.setComposingCodeRecord();
        scoreList().addAll(Arrays.asList(front, typed, row("天", "wu0", 100), row("晚", "j03", 100)));
        db.relatedScore = 1; // No phrase yet, only the pair.
        db.entered = new CountDownLatch(1);
        db.release = new CountDownLatch(0);
        server.postFinishInput();
        assertTrue(db.entered.await(5, TimeUnit.SECONDS));
        awaitWorkers();
        assertEquals(Collections.singletonList("天晚"), db.related);
    }

    /** A phrase goes to shared ngram context, even if the user switches tables before writing it. */
    @Test(timeout = 10000)
    public void phraseStaysInSharedNgram() throws Exception {
        phrase(row("你", "su3", 100), row("好", "cl3", 100));
        server.addLDPhrase(row("女", "sm3", 100), false);
        db.expectedWrites = new CountDownLatch(1);
        server.setTableName("cj", false, false);
        server.addLDPhrase(row("孩", "c96", 100), true);
        server.postFinishInput();
        assertTrue("phrase was not sent to shared ngram: " + db.writes, db.expectedWrites.await(5, TimeUnit.SECONDS));
        awaitWorkers();
        assertEquals(Collections.singletonList("ngram 你好"), new ArrayList<>(db.writes));
    }

    /** Review 6: a picked runtime phrase has no row, so its pick must not write a score. */
    @Test(timeout = 10000)
    public void runtimePhrasePickWritesNoScore() throws Exception {
        Mapping runtime = row("你好", "su3cl3", 100);
        runtime.setRuntimeBuiltPhraseRecord();
        server.learnRelatedPhraseAndUpdateScore(runtime);
        server.learnRelatedPhraseAndUpdateScore(row("天", "wu0", 100));
        server.setTableName("cj", false, false);
        // A worker without a first frame is not found by awaitWorkers.
        for (int i = 0; i < 100 && db.scored.isEmpty(); i++) Thread.sleep(20);
        awaitWorkers();
        assertEquals("the score belongs to the table of the pick", Collections.singletonList("phonetic 天"), db.scored);
    }

    /** LIME and its settings open in the process of the keyboard, and a changed table resets the caches: neither ends the input. */
    @Test(timeout = 20000)
    public void picksStayUntilTheInputEnds() throws Exception {
        Callable<?>[] events = {
                () -> new SearchServer(context),
                () -> { server.initialCache(); return null; },
                () -> { SearchServer.resetCache(true); return search("ab"); },
        };
        for (int i = 0; i < events.length; i++) {
            pickPair();
            events[i].call();
            db.related.clear();
            finishAndExpect("ngram 你好", "ngram 你好");
            assertEquals("event " + i, Collections.singletonList("你好"), db.related);
        }
    }

    private void pickPair() throws Exception {
        server.learnRelatedPhraseAndUpdateScore(row("你", "su3", 100));
        server.learnRelatedPhraseAndUpdateScore(row("好", "cl3", 100));
        assertEquals("both picks wait for the end of the input", 2, scoreList().size());
    }

    // Helpers

    private static Mapping row(String word, String code, int base) {
        Mapping row = new Mapping();
        row.setId(1);
        row.setWord(word);
        row.setCode(code);
        row.setBasescore(base);
        row.setExactMatchToCodeRecord();
        return row;
    }

    private void phrase(Mapping first, Mapping second) {
        server.addLDPhrase(first, false);
        server.addLDPhrase(second, true);
    }

    private void finishAndExpect(String... expected) throws Exception {
        db.writes.clear();
        db.expectedWrites = new CountDownLatch(expected.length);
        server.postFinishInput();
        boolean finished = db.expectedWrites.await(3, TimeUnit.SECONDS);
        assertNull("learning worker failed", workerError.get());
        assertTrue("missing writes: " + db.writes, finished);
        awaitWorkers();
        assertEquals(Arrays.asList(expected), new ArrayList<>(db.writes));
    }

    /** Joins every live thread that SearchServer started for learning. */
    private static void awaitWorkers() throws InterruptedException {
        for (Map.Entry<Thread, StackTraceElement[]> entry : Thread.getAllStackTraces().entrySet()) {
            for (StackTraceElement frame : entry.getValue()) {
                if (frame.getClassName().startsWith("org.limeime.SearchServer") && entry.getKey() != Thread.currentThread()) {
                    entry.getKey().join(5000);
                    assertFalse("worker still runs", entry.getKey().isAlive());
                    break;
                }
            }
        }
    }

    /** Types each prefix like the keyboard and returns the last list. */
    private List<Mapping> search(String... codes) throws Exception {
        List<Mapping> result = null;
        for (String code : codes) result = server.getMappingByCode(code, true, false);
        return result;
    }

    private String last(String code) throws Exception {
        List<String> words = words(search(code));
        return words.get(words.size() - 1);
    }

    private static List<String> words(List<Mapping> mappings) {
        List<String> words = new ArrayList<>();
        for (Mapping mapping : mappings) words.add(mapping.getWord());
        return words;
    }

    private static Field field(String name) throws Exception {
        Field field = SearchServer.class.getDeclaredField(name);
        field.setAccessible(true);
        return field;
    }

    @SuppressWarnings("unchecked")
    private static List<Mapping> scoreList() throws Exception {
        return (List<Mapping>) field("scorelist").get(null);
    }

    private static void clearSession() throws Exception {
        scoreList().clear();
        field("LDPhraseList").set(null, null);
        field("LDPhraseListArray").set(null, null);
    }
}

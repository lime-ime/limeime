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
import static org.junit.Assert.assertSame;
import static org.junit.Assert.assertThrows;
import static org.junit.Assert.assertTrue;

import android.content.Context;
import android.database.Cursor;

import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.limeime.core.LimeCore;
import org.limeime.limedb.FirstStart;
import org.limeime.limedb.SuppliedDatabase;
import org.sqlite.database.sqlite.SQLiteDatabase;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * The first start of LIME 7 in the live {@code lime.db}, with files of its own. FirstStartAppTest has the same work with the real functions
 * of the app. All data are made up. FirstStartTest.swift has the tests for iOS. See LIME7.md.
 */
@RunWith(AndroidJUnit4.class)
public class FirstStartTest {
    private static final String WORDS = "SELECT _id,code,word,score,basescore FROM phonetic ORDER BY _id";
    private static final String LEARNED = "SELECT context,word,userscore FROM ngram WHERE userscore>0 ORDER BY context,word";
    private static final String TONELESS = "SELECT word FROM phonetic WHERE code3r=? ORDER BY word";
    private static final String MODEL = "SELECT context,word,basescore FROM ngram WHERE basescore IS NOT NULL ORDER BY context,word";

    private Context context;
    private File folder, live, supplied;
    /** LIME has it open during the work. */
    private SQLiteDatabase open;

    /** lime.db of a user of LIME 6.1.38 */
    @Before
    public void createDatabase() throws Exception {
        context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        folder = new File(context.getCacheDir(), "first-start-" + System.nanoTime());
        assertTrue(folder.mkdirs());
        live = new File(folder, "lime.db");
        supplied = new File(folder, "supplied.db");
        copyDefault(live);
        copyDefault(supplied);
        try (SQLiteDatabase db = open(supplied)) {
            LdSearchTest.addModel(db);
        }
        SuppliedDatabase.setForTesting(supplied);
        open = SQLiteDatabase.openDatabase(live.getPath(), null, SQLiteDatabase.OPEN_READWRITE | SQLiteDatabase.WAL_WITH_ONE_CONNECTION);
        for (Object[] row : new Object[][]{
                {"ru3", "su", "你", 4}, // The user changed the code from su3 to ru3 (16a).
                {"su3cl3", null, "你好", 3}, {"ru4u;", "", "𠮷野家", 2}, // As after some imports (16b)
                {"cl3", "cl", "好", 0}, {"3", null, "ˇ", 0}}) {
            open.execSQL("INSERT INTO phonetic(code,code3r,word,score,basescore) VALUES(?,?,?,?,0)", row);
        }
        open.execSQL("INSERT INTO phonetic(code,code3r,word,score,basescore) VALUES('x','x',NULL,0,0)");
        open.execSQL("INSERT INTO related(pword,cword,score,basescore) VALUES('你好','世界',5,0)");
        open.execSQL("INSERT INTO related(pword,cword,score,basescore) VALUES('萊','姆',0,0)");
        open.execSQL("UPDATE related SET score=6 WHERE pword='咖' AND cword='啡館'");
    }

    @After
    public void deleteFiles() throws Exception {
        SuppliedDatabase.setForTesting(null);
        open.close();
        for (File file : folder.listFiles()) assertTrue(file.delete());
        assertTrue(folder.delete());
    }

    // The result: 16a to 16d

    @Test(timeout = 120000)
    public void bringsAllDataIntoTheSameFile() throws Exception {
        List<String> words = rows(WORDS), others = otherTables();
        assertTrue(needed());
        assertTrue(run(step -> { }));
        assertComplete(0);
        assertEquals("the rows of the tables stay", words, rows(WORDS));
        assertEquals("the other tables stay", others, otherTables());
        open.close();
        assertEquals(LimeCore.OK, LimeCore.settle(live).code);
        assertEquals("no other file", Arrays.asList("lime.db", "supplied.db"), sorted(folder.list()));
    }

    @Test(timeout = 120000)
    public void onlyThePairsOfTheUserStay() throws Exception {
        assertTrue(Integer.parseInt(rows("SELECT count(*) FROM related").get(0)) > 60_000);
        assertTrue(run(step -> { }));
        assertEquals(Arrays.asList("你好|世界|5", "咖|啡館|6", "萊|姆|0"), rows("SELECT pword,cword,score FROM related ORDER BY pword"));
    }

    /** Also with the present model: new words come, a count of the user stays, and no word comes two times. An empty table gets them again. */
    @Test(timeout = 240000)
    public void theEnglishWordsComeWithoutANewModel() throws Exception {
        assertTrue(FirstStart.run(context, live, supplied, () -> false, step -> { }));
        try (SQLiteDatabase db = open(supplied)) {
            db.execSQL("INSERT INTO dictionary(word,basescore,score) VALUES('he',20,0),('hello',10,0)");
            db.execSQL("INSERT OR REPLACE INTO metadata(key,value) VALUES('words_data','1')");
        }
        SuppliedDatabase.setForTesting(supplied);
        open.execSQL("INSERT INTO dictionary(word,basescore,score) VALUES('he',1,3),('mine',0,2)");
        assertFalse(FirstStart.isNeeded(open));
        assertTrue(FirstStart.needsWords(open));
        assertTrue(FirstStart.run(context, live, supplied, () -> false, step -> { }));
        assertFalse(FirstStart.needsWords(open));
        assertFalse(FirstStart.isNeeded(open));
        assertEquals("he:20:3 hello:10:0 mine:0:2", englishWords());
        open.execSQL("DELETE FROM dictionary");
        assertTrue(FirstStart.needsWords(open));
        assertTrue(FirstStart.run(context, live, supplied, () -> false, step -> { }));
        assertEquals("he:20:0 hello:10:0", englishWords());
    }

    private String englishWords() {
        StringBuilder words = new StringBuilder();
        try (Cursor row = open.rawQuery("SELECT word||':'||basescore||':'||score FROM dictionary ORDER BY word", null)) {
            while (row.moveToNext()) words.append(words.length() == 0 ? "" : " ").append(row.getString(0));
        }
        return words.toString();
    }

    @Test(timeout = 120000)
    public void aSecondRunChangesNothing() throws Exception {
        assertTrue(run(step -> { }));
        List<String> before = everything();
        assertFalse(needed());
        assertTrue(run(step -> { }));
        assertEquals(before, everything());
    }

    /** 16f. A backup has no supplied rows, and one of LIME 6 has no mark either. */
    @Test(timeout = 120000)
    public void aNewModelKeepsTheLearning() throws Exception {
        assertTrue(run(step -> { }));
        try (SQLiteDatabase db = open(supplied)) {
            db.execSQL("DELETE FROM ngram WHERE word='尼'");
            db.execSQL("UPDATE ngram SET basescore=-1.5 WHERE word='你好'");
            db.execSQL("INSERT INTO ngram(context,word,basescore) VALUES('','天氣',-3)");
            db.execSQL("UPDATE metadata SET value='2' WHERE key='ngram_data'");
        }
        SuppliedDatabase.setForTesting(supplied);
        assertTrue(needed());
        assertTrue(run(step -> { }));
        assertComplete(0);
        assertEquals(Collections.singletonList("-1.5|3"), rows("SELECT basescore,userscore FROM ngram WHERE context='' AND word='你好'"));
    }

    /** The user types with the tables and the learned words, while the model is not there yet. */
    @Test(timeout = 120000)
    public void theSearchIsPossibleBeforeTheModel() throws Exception {
        assertFalse(FirstStart.canSearch(open));
        List<String> found = new ArrayList<>();
        FirstStart.Steps look = step -> found.add(step + (FirstStart.canSearch(open) ? " " + (rows(MODEL).isEmpty() ? "tables" : "model") : ""));
        assertTrue(run(look));
        assertEquals(Arrays.asList("code3r", "learning tables", "model model", "related model"), found);
        // An import: again only after the quick steps
        open.execSQL(LdSearchTest.FORGET_FIRST_START);
        assertFalse(FirstStart.canSearch(open));
        found.clear();
        assertTrue(run(look));
        assertEquals(Arrays.asList("code3r", "learning model", "model model", "related model"), found);
    }

    /** LIME 6.1.39 notes there which related words it supplied. A new installation of LIME 7 does not have these tables. */
    @Test(timeout = 240000)
    public void theHelperTablesOfLime6GoWithTheLastStep() throws Exception {
        String helpers = "SELECT name FROM sqlite_master WHERE name IN ('related_update','supplied_version') ORDER BY name";
        for (int i = 0; i < 2; i++) { // The second time as after a restore of a backup of LIME 6
            open.execSQL("CREATE TABLE IF NOT EXISTS supplied_version(name TEXT PRIMARY KEY, version INTEGER NOT NULL)");
            open.execSQL("INSERT OR REPLACE INTO supplied_version VALUES('related',2)");
            open.execSQL("CREATE TABLE related_update(_id integer primary key, pword, cword)");
            if (i > 0) open.execSQL(LdSearchTest.FORGET_FIRST_START);
            IllegalStateException stop = new IllegalStateException();
            assertSame(stop, assertThrows(IllegalStateException.class, () -> run(step -> {
                if (step.equals("related")) throw stop;
            })));
            assertTrue("a stopped start keeps the note", rows(helpers).contains("supplied_version"));
            assertTrue(run(step -> { }));
            assertEquals(Collections.emptyList(), rows(helpers));
            assertComplete(0);
        }
    }

    // A stop: 16e

    @Test(timeout = 240000)
    public void afterAStopAtEachStepTheNextStartGoesOn() throws Exception {
        List<String> words = rows(WORDS);
        for (String place : new String[]{"code3r", "learning", "model", "related"}) {
            IllegalStateException error = new IllegalStateException(place);
            assertSame(error, assertThrows(IllegalStateException.class, () -> run(step -> {
                if (step.equals(place)) throw error;
            })));
            assertTrue(place, needed());
            assertEquals(place, words, rows(WORDS));
            assertEquals(place, Collections.singletonList("ok"), rows("PRAGMA quick_check"));
        }
        for (int most = 0; most < 30; most += 3) { // LIME stops it, for example for a restore.
            AtomicInteger asked = new AtomicInteger();
            int last = most;
            FirstStart.run(context, live, supplied, () -> asked.incrementAndGet() > last, step -> { });
        }
        assertFalse("a stop is no error of the data", FirstStart.isPaused(live));
        assertTrue(run(step -> { }));
        assertComplete(0);
    }

    // The user goes on typing: row 8 of section 5

    @Test(timeout = 240000)
    public void nothingIsLostIfTheUserLearnsDuringTheWork() throws Exception {
        Throwable[] error = new Throwable[1];
        Thread work = new Thread(() -> {
            try {
                assertTrue(run(step -> { }));
            } catch (Throwable e) {
                error[0] = e;
            }
        });
        work.start();
        int uses = 0;
        while (work.isAlive()) {
            open.execSQL("UPDATE phonetic SET score=score+1 WHERE word='你好'");
            uses++;
            Thread.sleep(20);
        }
        if (error[0] != null) throw new AssertionError(error[0]);
        assertEquals(Collections.singletonList(String.valueOf(3 + uses)), rows("SELECT score FROM phonetic WHERE word='你好'"));
        // What came after the step of the learning arrives with the next one.
        open.execSQL(LdSearchTest.FORGET_FIRST_START);
        assertTrue(run(step -> { }));
        assertComplete(uses);
    }

    @Test(timeout = 120000)
    public void anImportDuringTheWorkStartsItAgain() throws Exception {
        List<String> steps = new ArrayList<>();
        assertTrue(run(step -> {
            steps.add(step);
            if (steps.size() == 3) {
                open.execSQL("INSERT INTO phonetic(code,code3r,word,score,basescore) VALUES('5j/','wrong','中文',2,0)");
                open.execSQL(LdSearchTest.FORGET_FIRST_START);
            }
        }));
        assertEquals("two times", 8, steps.size());
        assertTrue(rows(LEARNED).contains("|中文|2"));
        assertEquals(Collections.singletonList("中文"), rows(TONELESS, "5j/"));
    }

    // An error

    @Test(timeout = 120000)
    public void anErrorOfTheDataPausesTheWork() throws Exception {
        List<String> words = rows(WORDS);
        open.setVersion(104); // lime-core needs 105.
        assertThrows(LimeCore.Failure.class, () -> run(step -> { }));
        assertEquals(words, rows(WORDS));
        assertTrue(needed());
        assertTrue("LIME does not repeat the same work at each start", FirstStart.isPaused(live));
        File failed = new File(folder, "first_start.failed");
        assertTrue(failed.setLastModified(System.currentTimeMillis() - 25 * 60 * 60 * 1000L));
        assertFalse(FirstStart.isPaused(live));
        open.setVersion(105);
        assertTrue(run(step -> { }));
        assertFalse(failed.exists());
        assertComplete(0);

        assertTrue("a full phone", FirstStart.canGoAway(LimeCore.DISK_FULL, 13));
        assertTrue("a file that cannot be read now", FirstStart.canGoAway(LimeCore.SQLITE, 10 | 3 << 8));
        assertTrue("somebody writes", FirstStart.canGoAway(LimeCore.DATABASE_BUSY, 5));
        for (int code : new int[]{LimeCore.DAMAGED, LimeCore.OTHER_SCHEMA, LimeCore.NEWER, LimeCore.ARGUMENT, LimeCore.INTERNAL}) {
            assertFalse(String.valueOf(code), FirstStart.canGoAway(code, 0));
        }
    }

    // Words that come into the tables after the first start

    /** lime_learning_update: the larger score wins, a word that the user removed stays away, and a second call changes nothing. */
    @Test(timeout = 240000)
    public void wordsOfAnImportAndLaterPicksArriveToo() throws Exception {
        assertTrue(run(step -> { }));
        for (int i = 0; i < 2; i++) {
            open.execSQL("UPDATE phonetic SET score=9 WHERE word='你好'"); // picked with the present search
            open.execSQL("UPDATE phonetic SET score=1 WHERE word='𠮷野家'"); // an older table
            if (i == 0) {
                open.execSQL("INSERT INTO phonetic(code,code3r,word,score,basescore) VALUES('5j/','5j/','中文',2,0),('wu0','wu0','天天',5,0)");
                open.execSQL("INSERT INTO ngram(context,word,userscore,customorder) VALUES('@','天天',0,-2)"); // removed by the user
            }
            open.execSQL(LdSearchTest.FORGET_FIRST_START); // as in an import
            assertTrue(needed());
            assertTrue(run(step -> { }));
            assertFalse(needed());
            List<String> learned = rows(LEARNED);
            assertTrue(learned.toString(), learned.containsAll(Arrays.asList("|你好|9", "|𠮷野家|2", "|中文|2", "你好|世界|5", "咖|啡館|6")));
            for (String row : learned) assertFalse(learned.toString(), row.startsWith("|天天|"));
        }
        open.delete("ngram", "word='中文'", null); // removed too, and an old table brings it again
        open.execSQL(LdSearchTest.FORGET_FIRST_START);
        assertTrue(run(step -> { }));
        assertFalse(rows(LEARNED).contains("|中文|2"));
    }

    // Helpers

    private boolean run(FirstStart.Steps steps) throws IOException {
        return FirstStart.run(context, live, supplied, () -> false, steps);
    }

    /** @param uses the number of uses of 你好 after {@link #createDatabase} */
    private void assertComplete(int uses) {
        assertFalse(needed());
        assertEquals(Collections.singletonList("你"), rows(TONELESS, "ru"));
        assertEquals(Collections.emptyList(), rows(TONELESS, "su"));
        assertEquals(Collections.singletonList("你好"), rows(TONELESS, "sucl"));
        assertEquals(Collections.singletonList("𠮷野家"), rows(TONELESS, "ruu;"));
        assertEquals(Collections.singletonList("好"), rows(TONELESS, "cl"));
        // A score of LIME 6 counts for the phrase, and for the place in the list of its code.
        assertEquals(sorted("|𠮷野家|2", "|你好|" + (3 + uses), "你好|世界|5", "咖|啡館|6", "@#phonetic/ru3|你|4", "@#phonetic/ru4u;|𠮷野家|2",
                "@#phonetic/su3cl3|你好|" + (3 + uses)), sorted(rows(LEARNED).toArray(new String[0])));
        try (SQLiteDatabase db = open(supplied)) {
            assertEquals("the model", rows(db, MODEL), rows(MODEL));
        }
        assertEquals(Collections.singletonList("ok"), rows("PRAGMA quick_check"));
    }

    private boolean needed() {
        return FirstStart.isNeeded(open);
    }

    /** All that a user can lose */
    private List<String> everything() {
        List<String> all = rows("SELECT _id,code,code3r,word,score,basescore FROM phonetic ORDER BY _id");
        all.addAll(rows("SELECT _id,pword,cword,score,basescore FROM related ORDER BY _id"));
        all.addAll(rows("SELECT context,word,basescore,userscore,customorder FROM ngram ORDER BY context,word"));
        all.addAll(otherTables());
        return all;
    }

    private List<String> otherTables() {
        List<String> counts = new ArrayList<>();
        for (String table : rows("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'lime_%' AND name NOT LIKE 'sqlite_%'"
                + " AND name NOT LIKE 'emoji_fts%' AND name IN ('im','keyboard','dictionary','cj','dayi','array','custom') ORDER BY name")) {
            counts.add(table + rows("SELECT count(*) FROM [" + table + "]"));
        }
        return counts;
    }

    private List<String> rows(String query, String... values) {
        return rows(open, query, values);
    }

    private static List<String> rows(SQLiteDatabase db, String query, String... values) {
        List<String> rows = new ArrayList<>();
        try (Cursor cursor = db.rawQuery(query, values)) {
            while (cursor.moveToNext()) {
                StringBuilder row = new StringBuilder();
                for (int i = 0; i < cursor.getColumnCount(); i++) row.append(i == 0 ? "" : "|").append(cursor.getString(i));
                rows.add(row.toString());
            }
        }
        return rows;
    }

    private static List<String> sorted(String... rows) {
        Arrays.sort(rows);
        return Arrays.asList(rows);
    }

    private static SQLiteDatabase open(File file) {
        return SQLiteDatabase.openDatabase(file.getPath(), null, SQLiteDatabase.OPEN_READWRITE);
    }

    private void copyDefault(File to) throws IOException {
        try (InputStream in = Lime6Seed.open(); OutputStream out = new FileOutputStream(to)) {
            byte[] buffer = new byte[65536];
            for (int n; (n = in.read(buffer)) > 0; ) out.write(buffer, 0, n);
        }
    }
}

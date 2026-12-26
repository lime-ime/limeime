package org.limeime.limedb;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertThrows;
import static org.junit.Assert.assertTrue;

import android.content.Context;
import android.database.Cursor;
import org.sqlite.database.sqlite.SQLiteDatabase;
import android.os.SystemClock;

import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;

import java.io.File;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;

/**
 * The new table of related words for a database that exists already. The words after 符 have the numbers of the table
 * since 2015: 合 6, 號 5, 碼 4, 咒 3. The numbers of the new table here are made up.
 */
@RunWith(AndroidJUnit4.class)
public class RelatedUpdateTest {
    private static final int NEW = 100;

    private final Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
    private final List<File> files = new ArrayList<>();
    private SQLiteDatabase db;
    private File source;

    @Before
    public void setUp() throws Exception {
        db = open("live", "('符', '合', 0, 6), ('符', '號', 0, 5), ('符', '碼', 0, 4), ('符', '咒', 0, 3)");
        SQLiteDatabase supplied = open("new", "('符', '號', 0, 700), ('符', '甲', 0, 500), ('符', '碼', 0, 300),"
                + " ('符', '咒', 0, 100)");
        source = new File(supplied.getPath());
        supplied.close();
    }

    @After
    public void tearDown() {
        db.close();
        for (File file : files) LimeDatabaseFile.delete(file);
    }

    @Test
    public void suppliedPairsThatWereNeverPickedAreReplaced() throws Exception {
        assertTrue(update().run(source));

        assertRelated("號|0|700", "甲|0|500", "碼|0|300", "咒|0|100");
        assertEquals(NEW, RelatedUpdate.version(db));
        assertTableIsComplete();
    }

    @Test
    public void learnedAndAddedPairsStay() throws Exception {
        db.execSQL("update related set score=3 where cword in ('合', '號')");
        // LIME gives 0 to a pair that it learned, and the user can add one with a number.
        db.execSQL("insert into related (pword, cword, score, basescore) values ('符', '水', 2, 0), ('符', '籙', 0, 0),"
                + " ('萊', '姆', 0, 50)");

        assertTrue(update().run(source));

        assertRelated("號|3|700", "合|3|6", "水|2|0", "甲|0|500", "碼|0|300", "咒|0|100", "籙|0|0");
        assertEquals(Collections.singletonList("50"), rows("select basescore from related where pword='萊'"));
    }

    @Test
    public void aNumberOfTheUserKeepsItsPlace() throws Exception {
        db.execSQL("update related set basescore=9 where cword='咒'"); // first
        db.execSQL("update related set basescore=1 where cword='號'"); // last

        assertTrue(update().run(source));

        assertEquals(Arrays.asList("咒", "甲", "碼", "號"),
                rows("select cword from related where pword='符' order by basescore desc"));
        assertEquals("the other pairs get the new number", Arrays.asList("500", "300"),
                rows("select basescore from related where cword in ('甲', '碼') order by basescore desc"));
    }

    @Test
    public void eachTableComesOnce() throws Exception {
        assertTrue(update().run(source));
        db.execSQL("delete from related where cword='甲'");
        assertFalse(update().run(source));
        assertRelated("號|0|700", "碼|0|300", "咒|0|100");

        // The next table comes again, and the indexes of the table before are no problem.
        assertTrue(new RelatedUpdate(db, context, NEW + 1).run(source));
        assertRelated("號|0|700", "甲|0|500", "碼|0|300", "咒|0|100");
        assertTableIsComplete();
    }

    @Test
    public void aDatabaseOfANewerLimeStaysAsItIs() throws Exception {
        assertTrue(update().run(source));
        assertFalse(new RelatedUpdate(db, context, NEW - 1).run(source));
        assertEquals(NEW, RelatedUpdate.version(db));
    }

    @Test
    public void anEmptyTableStaysEmpty() throws Exception {
        db.execSQL("delete from related");
        assertFalse(update().run(source));
        assertRelated();
        assertEquals(NEW, RelatedUpdate.version(db));
    }

    @Test
    public void aStopKeepsTheOldTableAndTheNextStartBeginsAgain() throws Exception {
        List<String> before = rows("select * from related order by _id");
        RelatedUpdate update = update();
        update.beforeReplace = () -> {
            assertEquals("the new rows are not visible yet", before, rows("select * from related order by _id"));
            throw new IllegalStateException("stopped");
        };
        assertThrows(IllegalStateException.class, () -> update.run(source));
        assertEquals(before, rows("select * from related order by _id"));
        assertEquals(1, RelatedUpdate.version(db));

        // What a killed process leaves behind.
        db.execSQL("create table if not exists related_update (_id integer primary key)");
        db.execSQL("insert into related_update values (1)");
        assertTrue(update().run(source));
        assertRelated("號|0|700", "甲|0|500", "碼|0|300", "咒|0|100");
        assertTableIsComplete();
    }

    /** The list of lime-core described the old rows. An empty one tells it to look at the rows. */
    @Test
    public void theListOfLime7DoesNotDescribeTheOldRows() throws Exception {
        db.execSQL("create table lime_related_base (part integer primary key, data blob not null)");
        db.execSQL("insert into lime_related_base values (0, x'00')");
        assertTrue(update().run(source));
        assertEquals(Collections.singletonList("0"), rows("select count(*) from lime_related_base"));
    }

    @Test
    public void picksDuringTheUpdateAreKept() throws Exception {
        RelatedUpdate update = update();
        update.beforeReplace = () -> {
            db.execSQL("update related set score=1 where cword='號'");
            db.execSQL("update related set score=1 where cword='合'");            // no longer supplied
            db.execSQL("insert into related (pword, cword, score) values ('符', '水', 1)");
            db.execSQL("insert into related (pword, cword, score) values ('符', '甲', 1)"); // only in the new table
        };
        assertTrue(update.run(source));
        assertRelated("號|1|700", "甲|1|500", "合|1|6", "水|1|0", "碼|0|300", "咒|0|100");
    }

    @Test
    public void anEditDuringTheUpdateBeginsItAgain() throws Exception {
        int[] runs = {0};
        RelatedUpdate update = update();
        update.beforeReplace = () -> {
            if (runs[0]++ > 0) return;
            db.execSQL("delete from related where cword='碼'");
            db.execSQL("update related set basescore=9 where cword='咒'");
        };
        assertTrue(update.run(source));
        assertEquals(2, runs[0]);
        assertEquals("咒", rows("select cword from related where pword='符' order by basescore desc").get(0));
        assertTableIsComplete();
    }

    /** The complete table. The keyboard reads the whole time and never waits long. */
    @Test
    public void theKeyboardDoesNotWaitForTheUpdate() throws Exception {
        File live = file("whole");
        try (java.io.InputStream input = context.getResources().openRawResource(org.limeime.R.raw.lime);
             java.io.OutputStream output = new java.io.FileOutputStream(live)) {
            LimeDatabaseFile.copy(input, output);
        }
        try (SQLiteDatabase whole = LimeDatabaseFile.open(live)) {
            whole.execSQL("update related set score=2 where _id % 100 = 7");
            List<String> learned = rows(whole, "select distinct pword || cword from related where score > 0 order by 1");
            boolean[] done = {false};
            long[] longest = {0};
            Thread keyboard = new Thread(() -> {
                while (!done[0]) {
                    long start = SystemClock.elapsedRealtime();
                    rows(whole, "select cword from related where pword='一' order by score desc, basescore desc limit 50");
                    longest[0] = Math.max(longest[0], SystemClock.elapsedRealtime() - start);
                    SystemClock.sleep(5);
                }
            });
            keyboard.start();
            long start = SystemClock.elapsedRealtime();
            assertTrue(new RelatedUpdate(whole, context, NEW).run(source));
            long all = SystemClock.elapsedRealtime() - start;
            done[0] = true;
            keyboard.join();
            android.util.Log.i("RelatedUpdateTest", "update " + all + " ms, longest wait " + longest[0] + " ms");

            assertEquals(learned, rows(whole, "select distinct pword || cword from related where score > 0 order by 1"));
            assertEquals(Collections.singletonList("0"), rows(whole, "select count(*) from related where score = 0"
                    + " and cword not in ('號', '甲', '碼', '咒')"));
            assertTrue("a key press waited " + longest[0] + " ms", longest[0] < 300);
        }
    }

    /** The table that comes with this LIME: its number, and all its numbers in the list of released ones. */
    @Test
    public void theDefaultDatabaseFitsToTheApp() throws Exception {
        File file = file("default");
        try (java.io.InputStream input = context.getResources().openRawResource(org.limeime.R.raw.lime);
             java.io.OutputStream output = new java.io.FileOutputStream(file)) {
            LimeDatabaseFile.copy(input, output);
        }
        java.util.Set<String> released = new java.util.HashSet<>();
        try (java.io.BufferedReader reader = new java.io.BufferedReader(new java.io.InputStreamReader(
                new java.util.zip.GZIPInputStream(context.getResources().openRawResource(org.limeime.R.raw.related_released)),
                java.nio.charset.StandardCharsets.UTF_8))) {
            for (String line; (line = reader.readLine()) != null; ) released.add(line);
        }
        try (SQLiteDatabase supplied = LimeDatabaseFile.open(file)) {
            assertEquals(RelatedUpdate.VERSION, RelatedUpdate.version(supplied));
            List<String> pairs = rows(supplied, "select pword || char(9) || cword || char(9) || basescore from related"
                    + " where cword <> ''");
            pairs.removeAll(released);
            assertEquals("add them to related_released.bin", Collections.emptyList(), pairs);
        }
    }

    // ---------------------------------------------------------------- helpers

    private RelatedUpdate update() {
        return new RelatedUpdate(db, context, NEW);
    }

    private File file(String name) {
        File file = new File(context.getCacheDir(), "related-update-" + name + ".db");
        LimeDatabaseFile.delete(file);
        files.add(file);
        return file;
    }

    private SQLiteDatabase open(String name, String pairs) {
        SQLiteDatabase database = SQLiteDatabase.openOrCreateDatabase(file(name), null);
        database.execSQL("CREATE TABLE related (_id integer primary key autoincrement, pword, cword,"
                + " score integer default 0 not null, basescore integer default 0)");
        database.execSQL("CREATE INDEX related_idx_pword on related (pword)");
        database.execSQL("insert into related (pword, cword, score, basescore) values " + pairs);
        return database;
    }

    private void assertRelated(String... expected) {
        assertEquals(Arrays.asList(expected), rows("select cword || '|' || score || '|' || basescore from related"
                + " where pword='符' order by score desc, basescore desc"));
    }

    /** Nothing of the update is left, and the table has the names and indexes that LIME needs. */
    private void assertTableIsComplete() {
        assertEquals(Collections.singletonList("related"),
                rows("select name from sqlite_master where type='table' and name like 'related%'"));
        assertEquals(Collections.emptyList(), rows("select name from sqlite_temp_master where name like 'related%'"));
        assertEquals("indexes for both words", Collections.singletonList("2"),
                rows("select count(*) from sqlite_master where type='index' and tbl_name='related'"));
        assertEquals(Collections.singletonList("ok"), rows("pragma integrity_check"));
    }

    private List<String> rows(String sql) {
        return rows(db, sql);
    }

    private static List<String> rows(SQLiteDatabase db, String sql) {
        List<String> rows = new ArrayList<>();
        try (Cursor cursor = db.rawQuery(sql, null)) {
            while (cursor.moveToNext()) {
                StringBuilder row = new StringBuilder();
                for (int i = 0; i < cursor.getColumnCount(); i++) row.append(i == 0 ? "" : "|").append(cursor.getString(i));
                rows.add(row.toString());
            }
        }
        return rows;
    }
}

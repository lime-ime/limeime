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

import android.content.ContentValues;
import android.database.Cursor;
import android.os.CancellationSignal;
import android.os.OperationCanceledException;
import android.os.SystemClock;

import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.function.ThrowingRunnable;
import org.junit.runner.RunWith;
import org.sqlite.database.DatabaseUtils;
import org.sqlite.database.sqlite.SQLiteCantOpenDatabaseException;
import org.sqlite.database.sqlite.SQLiteConstraintException;
import org.sqlite.database.sqlite.SQLiteDatabase;
import org.sqlite.database.sqlite.SQLiteDatabaseCorruptException;
import org.sqlite.database.sqlite.SQLiteDatabaseLockedException;
import org.sqlite.database.sqlite.SQLiteDoneException;
import org.sqlite.database.sqlite.SQLiteException;
import org.sqlite.database.sqlite.SQLiteStatement;

import java.io.File;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.Random;

/** The SQLite inside lime-core has the behaviour of android.database.sqlite, and lime.db is open in WAL with one connection. */
@RunWith(AndroidJUnit4.class)
public class SqliteLayerTest {
    private static final int LIVE = SQLiteDatabase.CREATE_IF_NECESSARY | SQLiteDatabase.NO_LOCALIZED_COLLATORS | SQLiteDatabase.WAL_WITH_ONE_CONNECTION;
    /** With a character above U+FFFF, an emoji and a zero character. */
    private static final String TEXT = "我\uD842\uDFB7😀a\u0000b\u20ac";

    private File folder, file;
    private SQLiteDatabase db;

    @Before
    public void createDatabase() {
        folder = new File(InstrumentationRegistry.getInstrumentation().getTargetContext().getCacheDir(), "layer-不-" + System.nanoTime());
        assertTrue(folder.mkdirs());
        file = new File(folder, "t.db");
        db = SQLiteDatabase.openDatabase(file.getPath(), null, LIVE, broken -> fail("damaged"));
        db.execSQL("CREATE TABLE t(_id INTEGER PRIMARY KEY, s TEXT, i INTEGER, r REAL, b BLOB)");
    }

    @After
    public void deleteFiles() {
        db.close();
        File[] files = folder.listFiles();
        if (files != null) for (File each : files) assertTrue(each.delete());
        assertTrue(folder.delete());
    }

    @Test
    public void theLiveFileIsInWalWithOneConnection() {
        assertFalse(db.isWriteAheadLoggingEnabled()); // of a pool with more connections
        assertEquals("wal", text(db, "PRAGMA journal_mode"));
        assertTrue(new File(file + "-wal").exists());
        db.close();
        assertFalse("one file after the end", new File(file + "-wal").exists());
        assertThrows(IllegalStateException.class, () -> db.execSQL("DELETE FROM t"));
        try (SQLiteDatabase copy = SQLiteDatabase.openDatabase(file.getPath(), null, SQLiteDatabase.OPEN_READWRITE | SQLiteDatabase.NO_LOCALIZED_COLLATORS)) {
            assertEquals("delete", text(copy, "PRAGMA journal_mode"));
        }
    }

    @Test
    public void valuesComeBackAsTheyWere() {
        ContentValues values = new ContentValues();
        values.put("s", TEXT);
        values.put("i", Long.MIN_VALUE);
        values.put("r", 1.5e10);
        values.put("b", new byte[]{0, 1, -1});
        assertEquals(1, db.insert("t", null, values));
        try (Cursor c = db.query("t", null, "_id=?", new String[]{"1"}, null, null, "_id", "5")) {
            assertEquals(1, c.getCount());
            assertTrue(c.moveToFirst());
            assertEquals(TEXT, c.getString(1));
            assertEquals(Long.MIN_VALUE, c.getLong(2));
            assertEquals("1.5e+10", c.getString(3));
            assertArrayEquals(new byte[]{0, 1, -1}, c.getBlob(4));
            int[] types = {Cursor.FIELD_TYPE_INTEGER, Cursor.FIELD_TYPE_STRING, Cursor.FIELD_TYPE_INTEGER, Cursor.FIELD_TYPE_FLOAT, Cursor.FIELD_TYPE_BLOB};
            for (int i = 0; i < types.length; i++) assertEquals("column " + i, types[i], c.getType(i));
            assertArrayEquals((TEXT + '\0').getBytes(StandardCharsets.UTF_8), c.getBlob(1));
            assertEquals(-1, c.getColumnIndex("nope"));
            assertEquals(3, c.getColumnIndexOrThrow("r"));
            assertThrows(IllegalStateException.class, () -> c.getString(9));
            assertThrows(SQLiteException.class, () -> c.getString(4));
            assertFalse(c.moveToNext());
            assertThrows(RuntimeException.class, () -> c.getString(1));
        }
        try (Cursor c = db.rawQuery("SELECT null,x'','0x1f',' 12ab','1.5x'", null)) {
            assertTrue(c.moveToFirst());
            assertTrue(c.isNull(0) && c.getString(0) == null && c.getLong(0) == 0);
            assertTrue(!c.isNull(1) && c.getBlob(1).length == 0);
            assertEquals(31, c.getLong(2));
            assertEquals(12, c.getInt(3));
            assertEquals(1.5, c.getDouble(4), 0);
        }
    }

    @Test
    public void aLongListAndALongRowAreComplete() {
        fill(60000);
        try (Cursor c = db.rawQuery("SELECT i,s FROM t ORDER BY _id", null)) {
            assertEquals(60000, c.getCount());
            for (int i = 0; c.moveToNext(); i++) if (c.getInt(0) != i || !c.getString(1).startsWith("字串" + i + "x")) fail("row " + i);
            for (int place : new int[]{59999, 3, 59998, 0}) {
                assertTrue(c.moveToPosition(place));
                assertEquals(place, c.getInt(0));
            }
        }
        assertTrue("a row above 2 MB", text(db, "SELECT group_concat(s) FROM t").length() > 2500000);
    }

    @Test
    public void changesAndErrorsAreThoseOfAndroid() {
        fill(100);
        db.beginTransaction();
        db.delete("t", null, null);
        db.endTransaction();
        assertEquals("taken back", 100, count(db, "SELECT count(*) FROM t"));
        ContentValues id = new ContentValues();
        id.put("_id", 1);
        assertEquals(-1, db.insertWithOnConflict("t", null, id, SQLiteDatabase.CONFLICT_IGNORE));
        assertEquals(-1, db.insert("t", null, id));
        assertThrows(SQLiteConstraintException.class, () -> db.insertOrThrow("t", null, id));
        ContentValues other = new ContentValues();
        other.put("s", "x");
        assertEquals(2, db.update("t", other, "_id>?", new String[]{"98"}));
        assertEquals(2, db.delete("t", "_id>?", new String[]{"98"}));
        assertThrows(SQLiteException.class, () -> db.execSQL("SELEC 不"));
        assertThrows(IllegalArgumentException.class, () -> db.execSQL("DELETE FROM t WHERE _id=?", new Object[]{1, 2}));
        assertThrows(SQLiteDoneException.class, () -> db.compileStatement("SELECT 1 WHERE 0").simpleQueryForLong());
        db.setVersion(105);
        assertEquals(105, db.getVersion());
    }

    @Test(timeout = 60000)
    public void aLongSearchCanBeStopped() {
        fill(3000);
        CancellationSignal signal = new CancellationSignal();
        new Thread(() -> {
            SystemClock.sleep(100);
            signal.cancel();
        }).start();
        assertThrows(OperationCanceledException.class, () -> {
            try (Cursor c = db.rawQuery("SELECT count(*) FROM t a,t b,t c", null, signal)) {
                c.moveToFirst();
            }
        });
    }

    @Test
    public void anotherConnectionReadsDuringAWriteAndAWriterWaits() {
        fill(200);
        try (SQLiteDatabase two = SQLiteDatabase.openDatabase(file.getPath(), null, LIVE, broken -> fail("damaged"))) {
            db.beginTransaction();
            try {
                db.execSQL("DELETE FROM t WHERE _id<100");
                assertEquals("the old rows", 200, count(two, "SELECT count(*) FROM t"));
                long start = SystemClock.uptimeMillis();
                assertThrows(SQLiteDatabaseLockedException.class, () -> two.execSQL("DELETE FROM t"));
                assertTrue(SystemClock.uptimeMillis() - start > 2000);
                db.setTransactionSuccessful();
            } finally {
                db.endTransaction();
            }
            assertEquals("the new rows", 101, count(two, "SELECT count(*) FROM t"));
        }
    }

    @Test
    public void anotherFileCanBeAttached() {
        File other = new File(folder, "g 不.db");
        try (SQLiteDatabase o = SQLiteDatabase.openOrCreateDatabase(other, null)) {
            o.execSQL("CREATE TABLE x(a)");
            o.execSQL("INSERT INTO x VALUES('ü')");
        }
        db.execSQL("ATTACH DATABASE ? AS other", new Object[]{other.getPath()});
        assertEquals("ü", text(db, "SELECT a FROM other.x"));
        db.execSQL("DETACH DATABASE other");
        assertEquals("wal", text(db, "PRAGMA journal_mode"));
    }

    /** The emoji search uses it with several words. */
    @Test
    public void fullTextSearchWorksWithSeveralWords() {
        db.execSQL("CREATE VIRTUAL TABLE e USING fts4(a, tokenize=unicode61)");
        db.execSQL("INSERT INTO e VALUES('red heart'),('red car'),('blue car')");
        assertEquals("red car", text(db, "SELECT group_concat(a) FROM e WHERE e MATCH 'red ca*'"));
        assertEquals(3, count(db, "SELECT count(*) FROM e WHERE e MATCH 'red OR blue'"));
    }

    @Test
    public void aFileThatIsNoDatabaseOrMissingStaysAsItIs() throws Exception {
        assertThrows(SQLiteCantOpenDatabaseException.class, () -> SQLiteDatabase.openDatabase(folder + "/none.db", null, 0, broken -> { }));
        File junk = new File(folder, "junk.db");
        byte[] bytes = new byte[20000];
        new Random(1).nextBytes(bytes);
        try (FileOutputStream out = new FileOutputStream(junk)) {
            out.write(bytes);
        }
        boolean[] told = {false};
        ThrowingRunnable open = () -> SQLiteDatabase.openDatabase(junk.getPath(), null, SQLiteDatabase.NO_LOCALIZED_COLLATORS, broken -> told[0] = true).close();
        assertThrows(SQLiteDatabaseCorruptException.class, open);
        assertTrue("LIME hears of it", told[0]);
        assertEquals(bytes.length, junk.length());
        try (SQLiteDatabase readOnly = SQLiteDatabase.openDatabase(file.getPath(), null, SQLiteDatabase.OPEN_READONLY)) {
            assertThrows(SQLiteException.class, () -> readOnly.execSQL("DELETE FROM t"));
        }
    }

    private void fill(int rows) {
        char[] tail = new char[40];
        Arrays.fill(tail, 'x');
        db.beginTransaction();
        try (SQLiteStatement insert = db.compileStatement("INSERT INTO t(s,i) VALUES(?,?)")) {
            for (int i = 0; i < rows; i++) {
                insert.bindString(1, "字串" + i + new String(tail));
                insert.bindLong(2, i);
                insert.executeInsert();
            }
            db.setTransactionSuccessful();
        } finally {
            db.endTransaction();
        }
    }

    /** Two files with the same name for the attached database, as for two imports. The columns are those of the present one. */
    @Test
    public void aCachedQuerySeesTheColumnsAfterAChange() {
        for (String columns : new String[]{"code,word,code3r", "code,word"}) {
            db.execSQL("ATTACH DATABASE ':memory:' AS sourceDB");
            db.execSQL("CREATE TABLE sourceDB.other(" + columns + ")");
            assertEquals(columns, columnsOf("SELECT * FROM sourceDB.other LIMIT 0"));
            db.execSQL("ALTER TABLE sourceDB.other ADD score");
            assertEquals(columns + ",score", columnsOf("SELECT * FROM sourceDB.other LIMIT 0"));
            db.execSQL("DETACH DATABASE sourceDB");
        }
    }

    private String columnsOf(String query) {
        try (Cursor row = db.rawQuery(query, null)) {
            return String.join(",", row.getColumnNames());
        }
    }

    private static String text(SQLiteDatabase db, String query) {
        try (Cursor row = db.rawQuery(query, null)) {
            assertTrue(row.moveToFirst());
            return row.getString(0);
        }
    }

    private static long count(SQLiteDatabase db, String query) {
        return DatabaseUtils.longForQuery(db, query, null);
    }
}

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
import static org.junit.Assert.assertTrue;

import android.content.Context;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;

import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.limeime.data.Record;
import org.limeime.global.LIMEUtilities;
import org.limeime.limedb.LimeDB;
import org.limeime.limedb.LimeHanConverter;

import java.io.File;
import java.io.FileOutputStream;
import java.lang.reflect.Field;
import java.nio.charset.StandardCharsets;
import java.util.Map;
import java.util.TreeMap;

/** hanconvertv2.db: the table 繁簡, the scores of characters, and how a new file replaces the one of an older LIME. */
@RunWith(AndroidJUnit4.class)
public class HanTableTest {
    private static final int TO_SIMPLIFIED = 1, TO_TRADITIONAL = 2;
    private static final String[] SIDE_FILES = {"", "-wal", "-shm", "-journal"};

    private Context context;
    private File installed;
    private File folder;

    @Before
    public void setUp() throws Exception {
        context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        installed = context.getDatabasePath("hanconvertv2.db");
        folder = new File(context.getCacheDir(), "han_table_test");
        assertTrue(folder.isDirectory() || folder.mkdir());
    }

    @After
    public void tearDown() throws Exception {
        for (File file : folder.listFiles()) file.delete();
        folder.delete();
        startNewProcess();
    }

    @Test
    public void simplifiedBecomesTheUsualTraditional() {
        assertEquals("發個別團復並乾煙簽獲鐘與愛裡", new LimeDB(context).hanConvert("发个别团复并干烟签获钟与爱里", TO_TRADITIONAL));
    }

    @Test
    public void traditionalBecomesSimplified() {
        assertEquals("发档刹叠沈才爱着炮佘", new LimeDB(context).hanConvert("發檔剎疊瀋纔愛著砲佘", TO_SIMPLIFIED));
    }

    /** The first five are normal 繁 words too. The first new table made 嶽父, 佔卜, 吉兇, 蝨目魚 and 夥食 of them. */
    @Test
    public void commonWordsBecomeTraditional() {
        LimeDB limeDB = new LimeDB(context);
        for (String word : new String[]{"岳父", "占卜", "吉凶", "虱目魚", "伙食"}) {
            assertEquals(word, limeDB.hanConvert(word, TO_TRADITIONAL));
        }
        assertEquals("嘩啦", limeDB.hanConvert("哗啦", TO_TRADITIONAL));
        assertEquals("淒涼", limeDB.hanConvert("凄凉", TO_TRADITIONAL));
    }

    /** 甦, 糢 and 伕 are other forms of common characters. The first new table did not change them. */
    @Test
    public void commonWordsBecomeSimplified() {
        LimeDB limeDB = new LimeDB(context);
        assertEquals("复苏", limeDB.hanConvert("復甦", TO_SIMPLIFIED));
        assertEquals("模糊", limeDB.hanConvert("糢糊", TO_SIMPLIFIED));
        assertEquals("车夫", limeDB.hanConvert("車伕", TO_SIMPLIFIED));
    }

    /** LIME made 齣隻颱麵繫 of the first five until 2026. */
    @Test
    public void traditionalTextStays() {
        String text = "出只台面系回球管表合考向板吃制念舍演曲照千效須注局佛克志核模夫致翻周幸背松欲彩欣升呆布秋巨";
        assertEquals(text, new LimeDB(context).hanConvert(text, TO_TRADITIONAL));
    }

    @Test
    public void otherTextStays() {
        String text = "abc 123，\uE000😀👨‍👩‍👧𠮷";
        for (int option : new int[]{0, TO_SIMPLIFIED, TO_TRADITIONAL}) {
            assertEquals(text, new LimeDB(context).hanConvert(text, option));
        }
    }

    /** LimeDBTest.testImportWithoutScoresGivesTheScoresOfAndroid has the same numbers on the iPhone. */
    @Test
    public void importWithoutScoresTakesTheScoresOfTheTable() throws Exception {
        Map<String, Integer> expected = new TreeMap<>();
        expected.put("我", 91696);
        expected.put("也", 38855);
        expected.put("是", 140405);
        expected.put("愛", 6692);
        File source = new File(folder, "han.cin");
        StringBuilder text = new StringBuilder("%chardef begin\n");
        // Each word has its own code, because the order of the rows of one code can limit their scores.
        char code = 'a';
        for (String word : expected.keySet()) text.append(code++).append(' ').append(word).append('\n');
        try (FileOutputStream stream = new FileOutputStream(source)) {
            stream.write(text.append("%chardef end\n").toString().getBytes(StandardCharsets.UTF_8));
        }

        LimeDB limeDB = new LimeDB(context);
        assertTrue(limeDB.openDBConnection(false));
        limeDB.clearTable("custom");
        try {
            limeDB.setFilename(source);
            limeDB.importTxtTable("custom", null);
            for (int i = 0; i < 100 && limeDB.countRecords("custom", null, null) < expected.size(); i++) Thread.sleep(100);
            Map<String, Integer> found = new TreeMap<>();
            for (Record record : limeDB.getRecordList("custom", null, false, 0, 0)) found.put(record.getWord(), record.getBasescore());
            assertEquals(expected, found);
            assertEquals(1, limeDB.getBaseScore("我們"));
            assertEquals(0, limeDB.getBaseScore("ㄅ"));
            // The later corrections gave 珏 a score and took the one of 薹.
            assertEquals(6, limeDB.getBaseScore("珏"));
            assertEquals(0, limeDB.getBaseScore("薹"));
        } finally {
            limeDB.clearTable("custom");
        }
    }

    @Test
    public void updateReplacesTheOldTable() throws Exception {
        installOldTable("DELETE", false);
        checkNewTable();
    }

    /** Android 9 uses WAL. The system stops the keyboard without closing its database, so -wal stays. */
    @Test
    public void updateReplacesTheOldTableAndItsWal() throws Exception {
        installOldTable("WAL", false);
        assertTrue(new File(installed.getPath() + "-wal").length() > 0);
        checkNewTable();
    }

    @Test
    public void updateReplacesTheOldTableAndItsJournal() throws Exception {
        installOldTable("DELETE", true);
        assertTrue(new File(installed.getPath() + "-journal").length() > 0);
        checkNewTable();
    }

    /** The settings and the keyboard have their own LimeDB in one process. */
    @Test
    public void openConnectionStillReadsAfterTheCopy() throws Exception {
        LimeDB open = new LimeDB(context);
        assertEquals("发", open.hanConvert("發", TO_SIMPLIFIED));
        checkNewTable();
        assertEquals("发", open.hanConvert("發", TO_SIMPLIFIED));
    }

    /** An error must not take the text of the user away. */
    @Test
    public void errorKeepsTheText() {
        SQLiteDatabase.deleteDatabase(installed);
        SQLiteDatabase empty = SQLiteDatabase.openOrCreateDatabase(installed, null);
        empty.setVersion(59);
        empty.close();
        try (LimeHanConverter converter = new LimeHanConverter(context)) {
            assertEquals("發個", converter.convert("發個", TO_SIMPLIFIED));
        }
    }

    private void checkNewTable() throws Exception {
        startNewProcess();
        assertEquals("发", new LimeDB(context).hanConvert("發", TO_SIMPLIFIED));
        assertEquals("發個", new LimeDB(context).hanConvert("发个", TO_TRADITIONAL));
    }

    /** Only a new process copies the file again. */
    private static void startNewProcess() throws Exception {
        Field current = LimeDB.class.getDeclaredField("hanDBIsCurrent");
        current.setAccessible(true);
        current.setBoolean(null, false);
    }

    /** A smaller table with other words, copied while its connection is open, as a stopped process leaves it. */
    private void installOldTable(String journal, boolean inTransaction) throws Exception {
        File old = new File(folder, "old.db");
        LIMEUtilities.copyRAWFile(context.getResources().openRawResource(R.raw.hanconvertv2), old);
        SQLiteDatabase db = SQLiteDatabase.openDatabase(old.getPath(), null, SQLiteDatabase.OPEN_READWRITE);
        try {
            db.execSQL("DELETE FROM TCSC WHERE rowid % 3 = 0");
            db.execSQL("UPDATE TCSC SET word = '舊'");
            db.execSQL("UPDATE SCTC SET word = '舊'");
            try (Cursor cursor = db.rawQuery("PRAGMA journal_mode = " + journal, null)) {
                assertTrue(cursor.moveToFirst());
                assertEquals(journal, cursor.getString(0).toUpperCase(java.util.Locale.US));
            }
            db.execSQL("PRAGMA cache_size = 1");     // write the pages before the end of the transaction
            db.beginTransaction();
            db.execSQL("CREATE TABLE more AS SELECT * FROM TCSC");
            db.execSQL("UPDATE TCSC SET score = score + 1");
            if (!inTransaction) {
                db.setTransactionSuccessful();
                db.endTransaction();
            }
            SQLiteDatabase.deleteDatabase(installed);
            for (String end : SIDE_FILES) {
                File from = new File(old.getPath() + end);
                if (from.exists()) assertTrue(LIMEUtilities.copyFile(from.getPath(), installed.getPath() + end, true));
            }
        } finally {
            if (db.inTransaction()) db.endTransaction();
            db.close();
        }
    }
}

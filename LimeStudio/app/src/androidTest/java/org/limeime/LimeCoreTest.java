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
import android.database.Cursor;
import org.sqlite.database.sqlite.SQLiteDatabase;

import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.limeime.core.LimeCore;
import org.limeime.core.LimeScores;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.Arrays;
import java.util.List;
import java.util.ArrayList;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;
import java.util.zip.ZipOutputStream;

/** lime-core runs inside LIME. LimeCoreTest.swift has the same tests for iOS. */
@RunWith(AndroidJUnit4.class)
public class LimeCoreTest {
    private static final String LEARNED = "SELECT context,word,userscore FROM ngram WHERE userscore>0 ORDER BY context,userscore DESC";

    private File folder, lime;

    /** A database of a user, made with the shipped file. It is open during each test, as in LIME. */
    @Before
    public void createDatabase() throws Exception {
        Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        // The strings of JNI would change this character in the path.
        folder = new File(context.getCacheDir(), "lime-core-𠮷-" + System.nanoTime());
        assertTrue(new File(folder, "temp").mkdirs());
        lime = new File(folder, "lime.db");
        try (InputStream in = context.getResources().openRawResource(R.raw.lime); OutputStream out = new FileOutputStream(lime)) {
            copy(in, out);
        }
        try (SQLiteDatabase db = SQLiteDatabase.openDatabase(lime.getPath(), null, SQLiteDatabase.OPEN_READWRITE)) {
            assertTrue(db.enableWriteAheadLogging());
            for (Object[] row : new Object[][]{{"su3", "你", 4}, {"su3cl3", "你好", 3}, {"ru4u;", "𠮷野家", 2}}) {
                db.execSQL("INSERT INTO phonetic(code,word,score,basescore) VALUES(?,?,?,0)", row);
            }
            db.execSQL("INSERT INTO related(pword,cword,score,basescore) VALUES('你好','世界',5,0)");
        }
    }

    @After
    public void deleteFiles() {
        delete(folder);
    }

    @Test(timeout = 60000)
    public void conversionTakesTheLearningAndLeavesTheTables() {
        List<String> rows = rows(lime, "SELECT code,word,score FROM phonetic ORDER BY _id");
        List<String> pairs = rows(lime, "SELECT count(*),total(score),total(basescore) FROM related");
        List<Long> places = new ArrayList<>();
        LimeCore.Result result = LimeCore.updateLearning(lime, (phase, done, total) -> places.add(done));
        assertEquals(result.toString(), LimeCore.OK, result.code);
        assertFalse("no progress", places.isEmpty());
        assertEquals(Arrays.asList("|你好|3", "|𠮷野家|2", "@#phonetic/ru4u;|𠮷野家|2", "@#phonetic/su3|你|4", "@#phonetic/su3cl3|你好|3", "你好|世界|5"), rows(lime, LEARNED));
        assertEquals(rows, rows(lime, "SELECT code,word,score FROM phonetic ORDER BY _id"));
        assertEquals(pairs, rows(lime, "SELECT count(*),total(score),total(basescore) FROM related"));
        assertEquals(Arrays.asList("ok"), rows(lime, "PRAGMA integrity_check"));

        assertEquals(LimeCore.OK, LimeCore.updateLearning(lime, null).code);
        assertEquals("a second call changes nothing", 6, rows(lime, LEARNED).size());
    }

    /** LIME has the file open. The package has no supplied row of the model. */
    @Test(timeout = 60000)
    public void backupHasTheOneDatabase() throws Exception {
        LimeCore.updateLearning(lime, null).orThrow();
        File backup = new File(folder, "backup.zip"), copy = new File(folder, "copy.db");
        try (SQLiteDatabase open = SQLiteDatabase.openDatabase(lime.getPath(), null, SQLiteDatabase.OPEN_READWRITE | SQLiteDatabase.WAL_WITH_ONE_CONNECTION)) {
            open.execSQL("INSERT INTO ngram(context,word,basescore) VALUES('','天氣',-3)");
            LimeCore.Result result = LimeCore.writePackage(lime, null, backup, null);
            assertEquals(result.toString(), LimeCore.OK, result.code);
        }
        try (ZipFile zip = new ZipFile(backup)) {
            ZipEntry entry = zip.getEntry("databases/lime.db");
            assertNotNull(entry);
            try (InputStream in = zip.getInputStream(entry); OutputStream out = new FileOutputStream(copy)) {
                copy(in, out);
            }
        }
        assertEquals(Arrays.asList("𠮷野家"), rows(copy, "SELECT word FROM phonetic WHERE score=2"));
        assertEquals(rows(lime, LEARNED), rows(copy, LEARNED));
        assertEquals(Arrays.asList("0"), rows(copy, "SELECT count(*) FROM ngram WHERE word='天氣'"));

        // The merge of the own backup finds everything there already.
        LimeCore.settle(lime).orThrow();
        List<String> learned = rows(lime, LEARNED);
        LimeCore.Result result = LimeCore.merge(lime, backup, new File(folder, "temp"), null);
        assertEquals(result.toString(), LimeCore.OK, result.code);
        assertEquals(learned, rows(lime, LEARNED));
        assertEquals(0, new File(folder, "temp").list().length);
    }

    @Test(timeout = 60000)
    public void errorsComeBackAsNumbers() {
        LimeCore.Result result = LimeCore.updateLearning(new File(folder, "missing.db"), null);
        assertEquals(result.toString(), LimeCore.SQLITE, result.code);
        assertEquals("SQLITE_CANTOPEN", 14, result.sqlite & 255);
        assertFalse(new File(folder, "missing.db").exists());
        assertEquals(LimeCore.NO_DATABASE, LimeCore.settle(new File(folder, "missing.db")).code);

        result = LimeCore.updateLearning(lime, (phase, done, total) -> false);
        assertEquals(result.toString(), LimeCore.CANCELLED, result.code);
    }

    /** LimeDBTest.swift has the same words and the same numbers for iOS. */
    @Test(timeout = 60000)
    public void charactersHaveTheSameScoresAsOnTheIphone() throws Exception {
        assertThrows(LimeCore.Failure.class, () -> new LimeScores(lime)); // It has no model.
        try (SQLiteDatabase db = SQLiteDatabase.openDatabase(lime.getPath(), null, SQLiteDatabase.OPEN_READWRITE)) {
            LdSearchTest.addModel(db);
            db.execSQL("DELETE FROM ngram");
            db.execSQL("INSERT INTO ngram(context,word,basescore) VALUES('','的',-1),('','我',-2),('','也',-3),('','是',-2.5),('','愛',-4),"
                    + "('','珏',-9),('','我們',-3)");
        }
        LimeScores scores = new LimeScores(lime);
        List<Integer> found = new ArrayList<>();
        for (String character : new String[]{"的", "我", "也", "是", "愛", "珏", "薹", "ㄅ", "𠮷"}) found.add(scores.score(character));
        assertEquals(Arrays.asList(310665, 34191, 3126, 9843, 331, 20, 0, 0, 0), found);
        scores.close();
        assertEquals("closed", 0, scores.score("的"));
    }

    /** 𠮷 is above U+FFFF. The path takes it to lime-core, and the report brings it back. */
    @Test(timeout = 60000)
    public void textAboveFFFFGoesInBothDirections() throws Exception {
        File backup = new File(folder, "𠮷.zip");
        try (ZipOutputStream out = new ZipOutputStream(new FileOutputStream(backup))) {
            // A colon is not permitted, so lime-core refuses the package and reports this name.
            out.putNextEntry(new ZipEntry("𠮷:"));
            out.closeEntry();
        }
        LimeCore.Result result = LimeCore.merge(lime, backup, new File(folder, "temp"), null);
        assertEquals(result.toString(), LimeCore.UNSAFE, result.code);
        assertEquals(result.toString(), 1, result.lines.size());
        assertEquals("𠮷:", result.lines.get(0).detail);
    }

    @Test(timeout = 60000)
    public void exceptionInTheProgressReachesTheCaller() {
        IllegalStateException expected = new IllegalStateException("from the callback");
        int[] calls = {0};
        IllegalStateException thrown = assertThrows(IllegalStateException.class, () -> LimeCore.updateLearning(lime, (phase, done, total) -> {
            calls[0]++;
            throw expected;
        }));
        assertSame(expected, thrown);
        assertEquals("the work goes on after an exception", 1, calls[0]);
    }

    /** Each row as one text */
    private static List<String> rows(File file, String query) {
        List<String> rows = new ArrayList<>();
        try (SQLiteDatabase db = SQLiteDatabase.openDatabase(file.getPath(), null, SQLiteDatabase.OPEN_READWRITE);
             Cursor cursor = db.rawQuery(query, null)) {
            while (cursor.moveToNext()) {
                StringBuilder row = new StringBuilder();
                for (int i = 0; i < cursor.getColumnCount(); i++) row.append(i == 0 ? "" : "|").append(cursor.getString(i));
                rows.add(row.toString());
            }
        }
        return rows;
    }

    private static void copy(InputStream in, OutputStream out) throws IOException {
        byte[] buffer = new byte[65536];
        for (int n; (n = in.read(buffer)) > 0; ) out.write(buffer, 0, n);
    }

    private static void delete(File file) {
        File[] files = file.listFiles();
        if (files != null) for (File inside : files) delete(inside);
        assertTrue(file.delete());
    }
}

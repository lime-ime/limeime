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
import android.net.Uri;
import android.os.SystemClock;

import androidx.lifecycle.Observer;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.junit.After;
import org.junit.AfterClass;
import org.junit.Before;
import org.junit.BeforeClass;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.limeime.core.LimePairs;
import org.limeime.data.Mapping;
import org.limeime.data.Related;
import org.limeime.global.LIME;
import org.limeime.data.ImConfig;
import org.limeime.limedb.FirstStart;
import org.limeime.limedb.LimeDB;
import org.limeime.limedb.SafetyBackup;
import org.limeime.limedb.SuppliedDatabase;
import org.limeime.ui.controller.DataTask;
import org.limeime.ui.controller.FirstStartTask;
import org.limeime.ui.controller.ManageImController;
import org.limeime.ui.controller.SetupImController;
import org.limeime.ui.view.LIMESettingsView;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.lang.reflect.Proxy;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;
import java.util.zip.ZipOutputStream;

/**
 * The first start of LIME 7 with the real functions of the app. FirstStartTest has the same work with a small host. All data
 * are made up. FirstStartAppTest.swift has the tests for iOS. See LIME7.md.
 *
 * <p>The switch is on only inside {@link #finish} and where a test says so. The lime.db that was on the device before is put
 * back at the end.
 */
@RunWith(AndroidJUnit4.class)
public class FirstStartAppTest {
    private static final String RELATED = LIME.DB_TABLE_RELATED;
    private static final List<String> LEARNED_AT_START = sorted("@#phonetic/ru3|你|4", "@#phonetic/su3cl3|你好|3", "|你好|3", "你好|世界|5", "咖|啡館|6");

    private static File savedDatabase;

    private Context context;
    private DBServer server;
    private LimeDB datasource;
    private File dir, supplied;

    @BeforeClass
    public static void saveDatabase() throws Exception {
        Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        DBServer.getInstance(context).datasource.whileClosed(live -> savedDatabase = LdSearchTest.saveLive(live));
    }

    @AfterClass
    public static void putDatabaseBack() throws Exception {
        Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LdSearchTest.putLiveBack(savedDatabase);
    }

    @Before
    public void setUp() throws Exception {
        assertEquals("the switch is on only in a build with the model", BuildConfig.LIME7, FirstStart.enabled);
        FirstStart.enabled = false;
        waitForTask();
        context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        server = DBServer.getInstance(context);
        datasource = server.datasource;
        replaceLive(context, defaultDatabase());
        execute("INSERT INTO phonetic(code,code3r,word,score,basescore) VALUES('ru3','su','你',4,0),('su3cl3',NULL,'你好',3,0)",
                "INSERT INTO related(pword,cword,score,basescore) VALUES('你好','世界',5,0),('萊','姆',0,0)",
                "UPDATE related SET score=6 WHERE pword='咖' AND cword='啡館'");
        dir = new File(context.getCacheDir(), "first-start-app-" + System.nanoTime());
        assertTrue(dir.mkdirs());
        supplied = new File(context.getCacheDir(), "first-start-supplied.db");
        SQLiteDatabase.deleteDatabase(supplied);
        write(supplied, defaultDatabase());
        try (SQLiteDatabase db = open(supplied)) {
            LdSearchTest.addModel(db);
        }
        SuppliedDatabase.setForTesting(supplied);
    }

    @After
    public void tearDown() throws Exception {
        LimeDB.beforePairWriteForTesting = null;
        LimeDB.pairWriteIsBusyForTesting = null;
        FirstStart.enabled = false;
        waitForTask();
        File[] files = dir.listFiles();
        if (files != null) for (File file : files) assertTrue(file.delete());
        assertTrue(dir.delete());
        SQLiteDatabase.deleteDatabase(supplied);
        SuppliedDatabase.setForTesting(null);
        FirstStart.enabled = BuildConfig.LIME7;
    }

    // The switch

    @Test(timeout = 120000)
    public void nothingHappensWithTheSwitchOff() throws Exception {
        assertFalse(server.needsFirstStart());
        FirstStartTask.start(context);
        SystemClock.sleep(500);
        server.importZippedDbRelated(relatedFile("INSERT INTO related(pword,cword,score,basescore) VALUES('甲','乙',0,100)"));
        importPhonetic();
        datasource.clearTable(RELATED);

        assertEquals(Collections.emptyList(), rows("SELECT name FROM sqlite_master WHERE name IN ('ngram','metadata','lime_related_base')"));
    }

    /** With the switch on, the page still shows how the restore ended, and the first start comes after it. */
    @Test(timeout = 240000)
    public void theAppStartsItAfterARestore() throws Exception {
        File backup = zip("lime6.zip", "databases/lime.db", copyOfLive());
        FirstStart.enabled = true;
        SetupImController controller = new SetupImController(context, server, new SearchServer(context));
        InstrumentationRegistry.getInstrumentation().runOnMainSync(() -> controller.startRestore(Uri.fromFile(backup)));
        long end = SystemClock.elapsedRealtime() + 120_000;
        while ((needed() || DataTask.isRunning()) && SystemClock.elapsedRealtime() < end) SystemClock.sleep(200);

        assertFalse(needed());
        assertEquals(LEARNED_AT_START, learned());
        assertEquals(context.getString(R.string.db_status_restore_ok), DataTask.takeResult());
    }

    // Danger 1: a write that has started, or comes while the database is closed. Row 8 of section 5.

    @Test(timeout = 60000)
    public void aPickWhileTheDatabaseIsClosedGoesIntoTheNewFile() throws Exception {
        byte[] newFile = copyOfLive();
        AtomicReference<Thread> user = new AtomicReference<>();
        AtomicBoolean hasEnded = new AtomicBoolean();
        datasource.whileClosed(live -> {
            user.set(new Thread(() -> {
                datasource.addOrUpdateRelatedPhraseRecord("丙", "丁");
                hasEnded.set(true);
            }));
            user.get().start();
            // LIME 6 gives up after 5 seconds, without a message.
            SystemClock.sleep(7000);
            assertFalse("it must wait for the new file", hasEnded.get());
            write(live, newFile);
        });
        user.get().join(10_000);
        assertTrue(hasEnded.get());
        assertEquals(Collections.singletonList("1"), score("丙", "丁"));
    }

    @Test(timeout = 240000)
    public void allThatTheUserLearnsDuringTheWorkAndABackupIsThere() throws Exception {
        List<String> words = new ArrayList<>();
        for (int i = 0; i < 200; i++) words.add((char) (0x4E00 + i) + "好");
        AtomicReference<Throwable> error = new AtomicReference<>();
        AtomicInteger count = new AtomicInteger();
        Thread user = new Thread(() -> {
            try {
                for (String word : words) {
                    datasource.addOrUpdateMappingRecord("phonetic", "su3cl3", word, 1);
                    datasource.addOrUpdateRelatedPhraseRecord(word, "世界");
                    count.incrementAndGet();
                    SystemClock.sleep(10);
                }
            } catch (Throwable e) {
                error.set(e);
            }
        });
        user.start();
        FirstStart.enabled = true;
        server.runFirstStart();
        List<String> before = words.subList(0, count.get());
        File backup = new File(dir, "backup.zip");
        server.backupDatabase(Uri.fromFile(backup));
        server.runFirstStart();
        FirstStart.enabled = false;
        user.join(60_000);
        assertFalse(user.isAlive());
        assertNull(error.get());
        finish();

        List<String> lost = new ArrayList<>(words);
        lost.removeAll(rows("SELECT word FROM phonetic WHERE score>0"));
        assertEquals("phrases", Collections.emptyList(), lost);
        lost.addAll(words);
        lost.removeAll(rows("SELECT context FROM ngram WHERE word='世界' AND userscore>0"));
        assertEquals("pairs", Collections.emptyList(), lost);
        assertEquals(Collections.singletonList("ok"), rows("PRAGMA quick_check"));
        File inBackup = unzip(backup, "lime.db");
        assertEquals(Collections.singletonList("ok"), rows(inBackup, "PRAGMA quick_check"));
        lost.addAll(before);
        lost.removeAll(rows(inBackup, "SELECT word FROM phonetic AS p WHERE score>0 AND"
                + " (EXISTS(SELECT 1 FROM related WHERE pword=p.word AND cword='世界' AND score>0)"
                + " OR EXISTS(SELECT 1 FROM ngram WHERE context=p.word AND word='世界' AND userscore>0))"));
        assertEquals("in the backup", Collections.emptyList(), lost);
    }

    // Restore: rows 5 and 6 of section 5

    @Test(timeout = 240000)
    public void restoreOfABackupOfLime6BringsOnlyItsLearning() throws Exception {
        File backup = zip("lime6.zip", "databases/lime.db", copyOfLive());
        execute("INSERT INTO phonetic(code,code3r,word,score,basescore) VALUES('5j/','5j/','中文',2,0)");
        finish();
        assertTrue(learned().contains("|中文|2"));
        server.restoreDatabase(backup.getPath());
        assertTrue(needed());
        finish();
        assertEquals(LEARNED_AT_START, learned());
        assertEquals(Collections.singletonList("ru"), rows("SELECT code3r FROM phonetic WHERE word='你'"));
    }

    /** The common schema has them on each platform. On a phone they are empty, and only a table with a name in {@code im} is in a list. */
    @Test(timeout = 480000)
    public void theTablesOfTheComputerStayEmptyAndInNoList() throws Exception {
        List<String> tables = sorted("array40", "array_ext_b", "array_ext_cd", "array_ext_ej", "array_phrase", "array_shortcode", "array_special",
                "phonetic_symbol");
        String names = "('" + String.join("','", tables) + "')";
        String present = "SELECT name FROM sqlite_master WHERE type='table' AND name IN " + names + " ORDER BY name";
        String format = "SELECT type||' '||name FROM sqlite_master WHERE name NOT LIKE 'sqlite_%' ORDER BY 1";
        String config = "INSERT INTO im(code,title,desc,keyboard) VALUES('%1$s','name','%1$s','lime'),('%1$s','keyboard','%1$s','lime')";
        execute(String.format(config, "phonetic"));
        File lime6 = zip("lime6.zip", "databases/lime.db", copyOfLive()), lime7 = new File(dir, "backup.zip");
        finish();
        assertEquals(tables, rows(present));
        execute("INSERT INTO array40(code,word,score,basescore) VALUES('a','甲',0,0)"); // as in the file of a computer
        for (String table : tables) execute(String.format(config, table)); // The file of DIME has them.
        String configs = "SELECT count(*) FROM im WHERE code IN " + names;
        List<String> before = rows(format);
        FirstStart.enabled = true;
        try {
            server.backupDatabase(Uri.fromFile(lime7));
        } finally {
            FirstStart.enabled = false;
        }
        assertEquals("in the backup", tables, rows(unzip(lime7, "lime.db"), present));
        for (String code : context.getResources().getStringArray(R.array.im_reverse_lookup_codes)) assertFalse(code, tables.contains(code));
        for (File backup : new File[]{lime7, lime6}) {
            server.restoreDatabase(backup.getPath());
            finish();
            assertEquals(backup.getName(), tables, rows(present));
            assertFalse("the note of LIME 6", rows(format).contains("table supplied_version"));
            if (backup == lime7) assertEquals("the format after a restore", before, rows(format));
            for (String table : tables) if (backup == lime6) assertEquals(table, Collections.singletonList("0"), rows("SELECT count(*) FROM " + table));
            assertEquals("the rows stay in the file", Collections.singletonList(backup == lime7 ? "16" : "0"), rows(configs));
            SearchServer search = new SearchServer(context);
            for (String field : new String[]{LIME.IM_FULL_NAME, null, LIME.DB_IM_COLUMN_KEYBOARD}) {
                List<ImConfig> list = search.getImConfigList(null, field);
                assertFalse("the other input methods stay", list.isEmpty());
                for (ImConfig one : list) assertFalse(one.getCode(), tables.contains(one.getCode()));
            }
        }
    }

    /** It has no supplied rows of the model. The words that came after the backup must not come back. */
    @Test(timeout = 240000)
    public void restoreOfABackupOfLime7() throws Exception {
        finish();
        File backup = new File(dir, "backup.zip");
        FirstStart.enabled = true;
        try {
            server.backupDatabase(Uri.fromFile(backup));
        } finally {
            FirstStart.enabled = false;
        }
        assertEquals("only the learning", Collections.singletonList("0"), rows(unzip(backup, "lime.db"), "SELECT count(*) FROM ngram WHERE basescore IS NOT NULL AND userscore=0"));
        datasource.addOrUpdateRelatedPhraseRecord("丙", "丁");
        execute(LdSearchTest.FORGET_FIRST_START);
        finish();
        assertTrue(learned().contains("丙|丁|1"));

        server.restoreDatabase(backup.getPath());
        assertTrue(needed());
        finish();
        assertEquals(LEARNED_AT_START, learned());
        assertEquals("the model is back", Collections.singletonList("6"), rows("SELECT count(*) FROM ngram WHERE basescore IS NOT NULL"));
    }

    @Test(timeout = 120000)
    public void aRefusedRestoreKeepsBothFiles() throws Exception {
        finish();
        File bad = zip("bad.zip", "databases/lime.db", new byte[20_000]);
        assertThrows(IOException.class, () -> server.restoreDatabase(bad.getPath()));
        assertFalse(needed());
        assertEquals(LEARNED_AT_START, learned());
    }

    @Test(timeout = 240000)
    public void aDamagedDatabaseComesBackFromTheSafetyCopyWithTheLearnedWords() throws Exception {
        finish();
        File backup = new File(dir, "backup.zip");
        server.backupDatabase(Uri.fromFile(backup));
        File aside = new File(context.getNoBackupFilesDir(), "lime.db.damaged");
        assertFalse(aside.exists());
        try {
            FirstStart.enabled = true;
            server.restoreDatabase(backup.getPath()); // The safety copy is a package of lime-core.
            datasource.close();
            write(live(), new byte[20_000]);
            assertTrue(datasource.openDBConnection(true));
            FirstStart.enabled = false;
            assertTrue(aside.exists());
            assertTrue(LimeDB.damageNoticeMessage(context).contains("安全備份"));
            finish();
            assertEquals(LEARNED_AT_START, learned());
        } finally {
            FirstStart.enabled = false;
            LimeDB.clearDamageNotice(context);
            aside.delete();
            for (File copy : SafetyBackup.list(context)) copy.delete();
        }
    }

    // Import: rows 13b to 13j of section 5

    /** It waits for the new file. If it has to wait too long, it says so. */
    @Test(timeout = 120000)
    public void anExportDuringTheReplacementIsCompleteOrFails() throws Exception {
        byte[] newFile = copyOfLive();
        File database = new File(dir, "related.limedb"), text = new File(dir, "related.txt");
        AtomicReference<File> export = new AtomicReference<>();
        AtomicBoolean isTextComplete = new AtomicBoolean();
        Thread user = new Thread(() -> {
            export.set(server.exportZippedDbRelated(database, null));
            isTextComplete.set(server.exportTxtTable(RELATED, text, null));
        });
        datasource.whileClosed(live -> {
            user.start();
            SystemClock.sleep(7000);
            assertNull(export.get());
            write(live, newFile);
        });
        user.join(60_000);
        assertNotNull(export.get());
        assertEquals(Collections.singletonList(String.valueOf(count())), rows(unzip(database, "related.db"), "SELECT count(*) FROM related"));
        assertTrue(isTextComplete.get());
        assertTrue(new String(readFile(text), StandardCharsets.UTF_8).contains("你好|世界|0|5"));

        datasource.holdDBConnection();
        try {
            assertNull(server.exportZippedDbRelated(database, null));
            assertFalse(server.exportTxtTable(RELATED, text, null));
        } finally {
            datasource.unHoldDBConnection();
        }
        assertFalse("no incomplete file", database.exists());
    }

    /** 13b and 13c: the export of one phone goes to another one. */
    @Test(timeout = 240000)
    public void anExportTakesItsListToTheOtherPhone() throws Exception {
        finish();
        File export = server.exportZippedDbRelated(new File(dir, "related.limedb"), null);
        assertNotNull(export);

        replaceLive(context, defaultDatabase());
        execute("INSERT INTO related(pword,cword,score,basescore) VALUES('乙','己',4,0)");
        finish();
        server.importZippedDbRelated(export);
        assertTrue(needed());
        finish();

        assertEquals("of the other phone", Collections.singletonList("4"), uses("乙", "己"));
        assertEquals(Collections.singletonList("5"), uses("你好", "世界"));
        assertEquals("an added pair without a use", Collections.singletonList("0"), uses("萊", "姆"));
        assertEquals("only the pairs of the user", 4, new SearchServer(context).countRelatedForManagement(null));
    }

    /** 13b, 13f and 13h: 5,000 pairs of the user in a file without a list, then the same in a text file (13e) */
    @Test(timeout = 480000)
    public void aFileWithoutAListLeavesAnEmptyOneAndLosesNoPair() throws Exception {
        File database = relatedFile("WITH RECURSIVE n(i) AS (SELECT 0 UNION ALL SELECT i+1 FROM n WHERE i<4999)"
                + " INSERT INTO related(pword,cword,score,basescore) SELECT char(19968+i),char(30000+i),0,0 FROM n");
        StringBuilder text = new StringBuilder();
        for (int i = 0; i < 5000; i++) text.append((char) (19968 + i)).append('|').append((char) (30000 + i)).append("|0|0\n");
        File textFile = new File(dir, "related.txt");
        write(textFile, text.toString().getBytes(StandardCharsets.UTF_8));

        for (boolean isText : new boolean[]{false, true}) {
            finish();
            if (isText) {
                AtomicBoolean ended = new AtomicBoolean();
                server.importTxtTable(textFile, RELATED, new org.limeime.global.LIMEProgressListener() {
                    @Override public void onProgress(long progress, long total, String status) { }
                    @Override public void onPostExecute(boolean success, String status, int code) { ended.set(true); }
                });
                long end = SystemClock.elapsedRealtime() + 60_000;
                while (!ended.get() && SystemClock.elapsedRealtime() < end) SystemClock.sleep(50);
                assertTrue("the text import must end", ended.get());
            } else {
                server.importZippedDbRelated(database);
            }
            assertEquals(Collections.emptyList(), list());
            finish();

            assertEquals("text: " + isText, Collections.singletonList("5000"), rows("SELECT count(*) FROM related WHERE length(cword)=1"
                    + " AND unicode(cword)-unicode(pword)=30000-19968 AND unicode(pword) BETWEEN 19968 AND 24967"));
            if (!isText) {
                assertEquals(Collections.singletonList("5"), uses("你好", "世界"));
                assertEquals(Collections.singletonList("0"), uses("萊", "姆"));
            }
            int own = 0;
            for (LimePairs.Pair pair : LimePairs.list(LdSearchTest.live())) {
                if (pair.state == LimePairs.OF_USER && pair.second.length() == 1 && pair.second.charAt(0) - pair.first.charAt(0) == 30000 - 19968) own++;
            }
            // 半空 is one of the 5,000, and LIME supplies this pair too, so it does not count as one of the user.
            assertEquals("lime-core has them too, text: " + isText, 4999, own);
        }
    }

    /** 13j */
    @Test(timeout = 120000)
    public void aRefusedImportKeepsTheListAndTheMark() throws Exception {
        finish();
        List<String> list = list(), pairs = pairs();
        for (File file : new File[]{zip("noise.limedb", "related.db", new byte[20_000]), relatedFile()}) {
            assertThrows(RuntimeException.class, () -> server.importZippedDbRelated(file));
            assertEquals(list, list());
            assertEquals(pairs, pairs());
            assertFalse(needed());
        }

        // A good file, and the import fails in its middle, and then in its last step.
        File good = relatedFile("INSERT INTO related(pword,cword,score,basescore) VALUES('甲','乙',0,100),('停','止',0,100)");
        for (String place : new String[]{"INSERT ON related WHEN NEW.pword='停'", "DELETE ON metadata"}) {
            execute("CREATE TRIGGER fails BEFORE " + place + " BEGIN SELECT RAISE(ABORT,'made up'); END");
            assertThrows(place, RuntimeException.class, () -> server.importZippedDbRelated(good));
            execute("DROP TRIGGER fails");
            assertEquals(place, list, list());
            assertEquals(place, pairs, pairs());
            assertFalse(place, needed());
        }
        server.importZippedDbRelated(good);
        assertEquals("only the triggers have stopped it", Collections.singletonList("0"), score("停", "止"));
        assertTrue(needed());
    }

    /** 13g: LIME_NEWER is no error. The words stay, and the rest of the work is done. */
    @Test(timeout = 120000)
    public void aListOfALaterVersionStays() throws Exception {
        finish();
        byte[] head = {'L', 'R', 'B', 2};
        StringBuilder newer = new StringBuilder();
        for (byte value : head) newer.append(String.format("%02x", value));
        for (byte value : MessageDigest.getInstance("SHA-256").digest(head)) newer.append(String.format("%02x", value));
        execute("CREATE TABLE IF NOT EXISTS lime_related_base(part INTEGER PRIMARY KEY, data BLOB NOT NULL)", "DELETE FROM lime_related_base", "INSERT INTO lime_related_base VALUES(0,x'" + newer + "')",
                LdSearchTest.FORGET_FIRST_START, "UPDATE phonetic SET code3r='x' WHERE word='你'");
        List<String> list = list(), pairs = pairs();
        finish();
        assertEquals(list, list());
        assertEquals(pairs, pairs());
        assertEquals(Collections.singletonList("ru"), rows("SELECT code3r FROM phonetic WHERE word='你'"));
    }

    /** A text file can have the scores of another phone, and any table can have them. */
    @Test(timeout = 120000)
    public void aTextImportOfAnyTableNeedsItAgain() throws Exception {
        for (String table : new String[]{"phonetic", "custom"}) {
            finish();
            File text = new File(dir, table + ".txt");
            write(text, "su3cl3|新好|0|7\n".getBytes(StandardCharsets.UTF_8));
            write(context.getDatabasePath("first_start.failed"), new byte[]{1});
            assertTrue(server.isFirstStartPaused());
            datasource.setFilename(text);
            datasource.importTxtTable(table, null);
            long end = SystemClock.elapsedRealtime() + 30_000;
            while (!needed() && SystemClock.elapsedRealtime() < end) SystemClock.sleep(50);
            assertTrue(table, needed());
            assertFalse("other data, so it is worth another try", server.isFirstStartPaused());
        }
    }

    /** The refused file changes nothing, so the search of lime-core goes on without another first start. */
    @Test(timeout = 120000)
    public void aTextThatIsNotUtf8NeedsNoOtherFirstStart() throws Exception {
        finish();
        List<String> before = rows("SELECT code||word||score FROM phonetic ORDER BY _id"), list = list();
        assertFalse(before.isEmpty());
        for (String table : new String[]{"phonetic", RELATED}) {
            File text = new File(dir, table + ".txt");
            write(text, new byte[]{'s', 'u', '3', '|', (byte) 0xA7, (byte) 0x41, '|', '0', '|', '7', '\n'}); // 你 in Big5
            AtomicBoolean refused = new AtomicBoolean();
            datasource.setFilename(text);
            datasource.importTxtTable(table, new org.limeime.global.LIMEProgressListener() {
                @Override public void onProgress(long progress, long total, String status) { }
                @Override public void onError(int code, String message) { refused.set(true); }
            });
            long end = SystemClock.elapsedRealtime() + 30_000;
            while (!refused.get() && SystemClock.elapsedRealtime() < end) SystemClock.sleep(50);
            assertTrue(table, refused.get());
            assertFalse(table, needed());
            assertEquals(before, rows("SELECT code||word||score FROM phonetic ORDER BY _id"));
            assertEquals(list, list());
        }
    }

    /** 13i: a pair of the table that LIME supplied has no use, so it goes away. A pair that the user adds stays, also without a use. */
    @Test(timeout = 120000)
    public void aPairOfOursThatTheUserAddsAgainBelongsToTheUser() throws Exception {
        String[] words = rows("SELECT pword||'|'||cword FROM related WHERE score=0 AND basescore>0 AND cword<>'' ORDER BY _id LIMIT 1").get(0).split("\\|");
        finish();
        assertEquals(Collections.emptyList(), uses(words[0], words[1]));
        FirstStart.enabled = true; // as in the app: the page then writes to lime-core
        try {
            assertTrue(new ManageImController(new SearchServer(context)).addRelatedPhrase(words[0], words[1], 0));
        } finally {
            FirstStart.enabled = false;
        }
        execute(LdSearchTest.FORGET_FIRST_START);
        finish();
        assertEquals(Collections.singletonList("0"), uses(words[0], words[1]));
    }

    /** The page of the related words was open before the numbers of the pairs changed. */
    @Test(timeout = 120000)
    public void anOpenPageChangesOnlyItsOwnPair() {
        SearchServer search = new SearchServer(context);
        ManageImController controller = new ManageImController(search);
        Related old = null;
        for (Related pair : search.searchRelatedForManagement("你好", 100, 0)) if ("世界".equals(pair.getCword())) old = pair;
        assertNotNull(old);
        execute("UPDATE related SET _id=1000000 WHERE _id=" + old.getId(),
                "UPDATE related SET _id=" + old.getId() + " WHERE pword='咖' AND cword='啡館'");

        controller.updateRelatedPhrase(old, "你好", "地球");
        assertEquals(Collections.singletonList("6"), score("咖", "啡館"));
        assertEquals(Collections.singletonList("5"), score("你好", "地球"));
        int count = count();
        controller.deleteRelatedPhrase(old);
        assertEquals("the pair is not there any more", count, count());
        old.setCword("地球");
        controller.deleteRelatedPhrase(old);
        assertEquals(Collections.emptyList(), score("你好", "地球"));
        assertEquals(Collections.singletonList("6"), score("咖", "啡館"));
    }

    @Test(timeout = 120000)
    public void anImportedTableGetsRightTonelessCodes() throws Exception {
        finish();
        importPhonetic();
        assertTrue(needed());
        finish();
        assertEquals(Collections.singletonList("sucl"), rows("SELECT code3r FROM phonetic WHERE word='新好'"));
    }

    /** A replacement can take longer than the 3 seconds that the main thread waits for its other writes. */
    @Test(timeout = 60000)
    public void whatTheUserPicksOnTheMainThreadIsLearnedInOrderAfterALongReplacement() throws Exception {
        // The made-up supplied file of this test has no English words. In the app they come with the supplied database.
        execute("INSERT OR IGNORE INTO dictionary(word,basescore) VALUES('super',1)");
        String word = rows("SELECT word FROM dictionary ORDER BY word LIMIT 1").get(0);
        String english = "SELECT score FROM dictionary WHERE word='" + word.replace("'", "''") + "'";
        int before = Integer.parseInt(rows(english).get(0));
        AtomicReference<Long> waited = new AtomicReference<>();
        List<String> order = Collections.synchronizedList(new ArrayList<>());
        datasource.whileClosed(live -> {
            InstrumentationRegistry.getInstrumentation().runOnMainSync(() -> {
                long start = SystemClock.elapsedRealtime();
                datasource.recordEmojiUsage("🍋", 1000L, () -> order.add("first"));
                datasource.recordEnglishUsage(word);
                datasource.recordEmojiUsage("🍋", 2000L, () -> order.add("second"));
                waited.set(SystemClock.elapsedRealtime() - start);
            });
            SystemClock.sleep(4000);
            assertEquals("nothing is written into the old file", Collections.emptyList(), order);
        });
        long end = SystemClock.elapsedRealtime() + 20_000;
        while (order.size() < 2 && SystemClock.elapsedRealtime() < end) SystemClock.sleep(50);

        assertTrue("the keyboard does not wait: " + waited.get() + " ms", waited.get() < 1000);
        assertEquals(Arrays.asList("first", "second"), order);
        assertEquals(Collections.singletonList("2000|2"),
                rows("SELECT last_used||'|'||use_count FROM emoji_user WHERE value='🍋'"));
        assertEquals(String.valueOf(before + 1), rows(english).get(0));
    }

    /** The user can use all pages. Only an import or a restore has to wait, and says why. */
    @Test(timeout = 240000)
    public void theFirstStartShowsNoProgress() throws Exception {
        List<String> shown = Collections.synchronizedList(new ArrayList<>()), errors = Collections.synchronizedList(new ArrayList<>());
        SetupImController controller = new SetupImController(context, server, new SearchServer(context));
        controller.setSettingsView((LIMESettingsView) Proxy.newProxyInstance(getClass().getClassLoader(),
                new Class<?>[]{LIMESettingsView.class}, (proxy, method, arguments) -> {
                    if (method.getName().equals("onError")) errors.add((String) arguments[0]);
                    return null;
                }));
        Observer<DataTask.State> observer = state -> {
            if (state.progress != null) shown.add(state.progress);
        };
        AtomicBoolean wasBusy = new AtomicBoolean();
        InstrumentationRegistry.getInstrumentation().runOnMainSync(() -> DataTask.state().observeForever(observer));
        try {
            shown.clear(); // the last state of an earlier test
            FirstStart.enabled = true;
            FirstStartTask.start(context);
            long end = SystemClock.elapsedRealtime() + 120_000;
            while (needed() && SystemClock.elapsedRealtime() < end) {
                if (!wasBusy.get()) InstrumentationRegistry.getInstrumentation().runOnMainSync(() -> wasBusy.set(controller.refuseIfBusy()));
                SystemClock.sleep(20);
            }
            waitForTask();
            InstrumentationRegistry.getInstrumentation().waitForIdleSync();
        } finally {
            InstrumentationRegistry.getInstrumentation().runOnMainSync(() -> DataTask.state().removeObserver(observer));
        }
        assertFalse(needed());
        assertTrue(wasBusy.get());
        assertEquals(Collections.singletonList(context.getString(R.string.error_first_start_running)), errors);
        assertEquals(Collections.emptyList(), shown);
    }

    // A write of a pair that meets the end of the first start, or another writer

    @Test(timeout = 240000)
    public void aPairThatTheUserLearnsAsTheFirstStartEndsIsThere() {
        finishBeforeTheWrite();
        datasource.addOrUpdateRelatedPhraseRecord("晚間", "世界");
        assertFalse("the first start ran between the question and the write", needed());
        assertEquals(Collections.singletonList("1"), uses("晚間", "世界"));
    }

    @Test(timeout = 120000)
    public void aPairIsKeptWhileAnotherWriterHasTheDatabase() {
        AtomicInteger busy = new AtomicInteger();
        try (SQLiteDatabase other = open(live())) {
            LimeDB.beforePairWriteForTesting = () -> {
                LimeDB.beforePairWriteForTesting = null;
                other.beginTransactionNonExclusive();
            };
            LimeDB.pairWriteIsBusyForTesting = () -> {
                if (busy.getAndIncrement() == 0) other.endTransaction();
            };
            try {
                assertEquals(1, datasource.addOrUpdateRelatedPhraseRecord("晚間", "世界"));
            } finally {
                if (other.inTransaction()) other.endTransaction();
            }
        }
        assertEquals("the write waited for the other writer", 1, busy.get());
        assertEquals(Collections.singletonList("1"), score("晚間", "世界"));
    }

    @Test(timeout = 240000)
    public void aPickedPairIsNotRaisedInRelatedWhenTheFirstStartEnds() {
        Mapping picked = null;
        for (Mapping next : datasource.getRelatedPhrase("你好", false)) if ("世界".equals(next.getWord())) picked = next;
        assertNotNull(picked);
        List<String> after = new ArrayList<>();
        finishBeforeTheWrite(() -> after.addAll(score("你好", "世界")));
        datasource.addScore(picked);
        assertEquals(1, after.size());
        assertEquals(after, score("你好", "世界"));
    }

    @Test(timeout = 240000)
    public void aPairThatTheUserDeletesAsTheFirstStartEndsStaysAway() {
        SearchServer search = new SearchServer(context);
        ManageImController controller = new ManageImController(search);
        Related old = null;
        for (Related pair : search.searchRelatedForManagement("你好", 100, 0)) if ("世界".equals(pair.getCword())) old = pair;
        assertNotNull(old);
        finishBeforeTheWrite();
        controller.deleteRelatedPhrase(old);
        assertFalse(needed());
        assertEquals(Collections.emptyList(), uses("你好", "世界"));
    }

    @Test(timeout = 240000)
    public void aListThatTheUserEmptiesAsTheFirstStartEndsStaysEmpty() {
        finishBeforeTheWrite();
        datasource.clearTable(RELATED);
        assertFalse(needed());
        assertEquals(Collections.emptyList(), uses("你好", "世界"));
    }

    // Helpers

    private void finishBeforeTheWrite() {
        finishBeforeTheWrite(() -> { });
    }

    /** The complete first start runs once, between the question where a pair goes and the write. */
    private void finishBeforeTheWrite(Runnable then) {
        LimeDB.beforePairWriteForTesting = () -> {
            LimeDB.beforePairWriteForTesting = null;
            try {
                finish();
            } catch (IOException e) {
                throw new AssertionError(e);
            }
            // As in a build of LIME 7, the switch stays on. The write asks it again. tearDown turns it off.
            FirstStart.enabled = true;
            then.run();
        };
    }

    /** Runs the first start until it is done. */
    private void finish() throws IOException {
        FirstStart.enabled = true;
        try {
            for (int i = 0; i < 20 && needed(); i++) server.runFirstStart();
        } finally {
            FirstStart.enabled = false;
        }
        assertFalse(needed());
    }

    private boolean needed() {
        try (SQLiteDatabase db = open(live())) {
            return FirstStart.isNeeded(db);
        }
    }

    private void waitForTask() {
        long end = SystemClock.elapsedRealtime() + 60_000;
        while (DataTask.isRunning() && SystemClock.elapsedRealtime() < end) SystemClock.sleep(50);
        assertFalse("the task must end", DataTask.isRunning());
    }

    private File live() {
        return context.getDatabasePath(LIME.DATABASE_NAME);
    }

    private List<String> learned() {
        return sorted(rows("SELECT context||'|'||word||'|'||userscore FROM ngram WHERE userscore>0").toArray(new String[0]));
    }

    private static List<String> sorted(String... rows) {
        Arrays.sort(rows);
        return Arrays.asList(rows);
    }

    /** The list of LIME 6.2 of its own pairs. LIME 7 does not make one, because the model has the next words. */
    private List<String> list() {
        if (rows("SELECT 1 FROM sqlite_master WHERE name='lime_related_base'").isEmpty()) return Collections.emptyList();
        return rows("SELECT part||'|'||length(data)||'|'||hex(substr(data,1,64)) FROM lime_related_base ORDER BY part");
    }

    private List<String> pairs() {
        return rows("SELECT _id||'|'||pword||'|'||coalesce(cword,'')||'|'||score||'|'||basescore FROM related ORDER BY _id");
    }

    private int count() {
        return Integer.parseInt(rows("SELECT count(*) FROM related").get(0));
    }

    private List<String> score(String first, String next) {
        return rows("SELECT score FROM related WHERE pword='" + first + "' AND cword='" + next + "'");
    }

    /** The uses of a pair of the user in lime-core, or an empty list */
    private static List<String> uses(String first, String second) {
        try {
            for (LimePairs.Pair pair : LimePairs.list(LdSearchTest.live())) {
                if (pair.state != LimePairs.REMOVED && pair.first.equals(first) && pair.second.equals(second)) return Collections.singletonList(String.valueOf(pair.uses));
            }
            return Collections.emptyList();
        } catch (IOException e) {
            throw new AssertionError(e);
        }
    }

    private File relatedFile(String... inserts) throws IOException {
        List<String> sql = new ArrayList<>(Collections.singletonList("CREATE TABLE related(_id INTEGER PRIMARY KEY AUTOINCREMENT,"
                + "pword TEXT,cword TEXT,score INTEGER,basescore INTEGER)"));
        sql.addAll(Arrays.asList(inserts));
        return zip("related" + System.nanoTime() + ".limedb", "related.db", database(sql));
    }

    /** A file with a wrong toneless code */
    private void importPhonetic() throws IOException {
        server.importZippedDb(zip("phonetic.limedb", "phonetic.db", database(Arrays.asList(
                "CREATE TABLE custom(_id INTEGER PRIMARY KEY AUTOINCREMENT,code TEXT,code3r TEXT,word TEXT,related TEXT,score INTEGER,"
                        + "basescore INTEGER)",
                "CREATE TABLE im(_id INTEGER PRIMARY KEY AUTOINCREMENT,code TEXT,title TEXT,desc TEXT,keyboard TEXT,disable BOOLEAN,"
                        + "selkey TEXT,endkey TEXT,spacestyle TEXT)",
                "INSERT INTO custom(code,code3r,word,score,basescore) VALUES('su3cl3','wrong','新好',0,1)",
                "INSERT INTO im(code,title,desc) VALUES('custom','name','新表')"))), "phonetic");
    }

    private byte[] database(List<String> statements) throws IOException {
        File file = new File(dir, "made" + System.nanoTime() + ".db");
        try (SQLiteDatabase db = SQLiteDatabase.openOrCreateDatabase(file, null)) {
            for (String sql : statements) db.execSQL(sql);
            db.setVersion(105);
        }
        return readFile(file);
    }

    private byte[] copyOfLive() throws IOException {
        byte[][] copy = new byte[1][];
        datasource.whileClosed(live -> copy[0] = readFile(live));
        return copy[0];
    }

    private byte[] defaultDatabase() throws IOException {
        try (InputStream input = Lime6Seed.open()) {
            return readAll(input);
        }
    }

    private static void replaceLive(Context context, byte[] content) throws IOException {
        LimeDB datasource = DBServer.getInstance(context).datasource;
        datasource.whileClosed(live -> {
            for (String suffix : new String[]{"", "-journal", "-wal", "-shm"}) {
                File old = new File(live.getPath() + suffix);
                if (old.exists()) assertTrue(old.delete());
            }
            if (content != null) write(live, content);
        });
        datasource.ensureCurrentDatabase();
        SearchServer.resetCache(true);
    }

    private void execute(String... statements) {
        try (SQLiteDatabase db = open(live())) {
            for (String sql : statements) db.execSQL(sql);
        }
    }

    private static SQLiteDatabase open(File file) {
        // The empty handler keeps this test from deleting a damaged file itself.
        return SQLiteDatabase.openDatabase(file.getPath(), null,
                SQLiteDatabase.OPEN_READWRITE | SQLiteDatabase.NO_LOCALIZED_COLLATORS, damaged -> { });
    }

    private List<String> rows(String sql) {
        return rows(live(), sql);
    }

    private static List<String> rows(File file, String sql) {
        List<String> rows = new ArrayList<>();
        if (!file.exists()) return Collections.singletonList("no file " + file.getName());
        try (SQLiteDatabase db = open(file); Cursor cursor = db.rawQuery(sql, null)) {
            while (cursor.moveToNext()) rows.add(cursor.getString(0));
        }
        return rows;
    }

    private File zip(String name, String entry, byte[] content) throws IOException {
        File file = new File(dir, name);
        try (ZipOutputStream output = new ZipOutputStream(new FileOutputStream(file))) {
            output.putNextEntry(new ZipEntry(entry));
            output.write(content);
            output.closeEntry();
        }
        return file;
    }

    private File unzip(File zip, String name) throws IOException {
        try (ZipFile input = new ZipFile(zip)) {
            for (ZipEntry entry : Collections.list(input.entries())) {
                if (!new File(entry.getName()).getName().equals(name)) continue;
                File file = new File(dir, "unzipped" + System.nanoTime() + ".db");
                try (InputStream content = input.getInputStream(entry)) {
                    write(file, readAll(content));
                }
                return file;
            }
        }
        throw new AssertionError(name + " is not in the backup");
    }

    private static byte[] readFile(File file) throws IOException {
        try (InputStream input = new FileInputStream(file)) {
            return readAll(input);
        }
    }

    private static byte[] readAll(InputStream input) throws IOException {
        ByteArrayOutputStream output = new ByteArrayOutputStream();
        byte[] buffer = new byte[65536];
        for (int count; (count = input.read(buffer)) != -1; ) output.write(buffer, 0, count);
        return output.toByteArray();
    }

    private static void write(File file, byte[] content) throws IOException {
        try (FileOutputStream output = new FileOutputStream(file)) {
            output.write(content);
        }
    }
}

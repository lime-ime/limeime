/*
 * Integration tests for the DB 105 seed, upgrade, restore, repair, and emoji
 * refresh paths.
 */
package org.limeime;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import android.content.Context;
import android.database.Cursor;
import org.sqlite.database.sqlite.SQLiteDatabase;

import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.limeime.global.LIME;
import org.limeime.limedb.LimeDB;

import org.limeime.data.Mapping;
import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.zip.ZipEntry;
import java.util.zip.ZipOutputStream;

@RunWith(AndroidJUnit4.class)
public class LimeDB105IntegrationTest {

    private Context appContext;
    private File appDb;
    private File appDbWal;
    private File appDbShm;
    private File appDbJournal;
    private File originalDbBackup;
    private boolean hadOriginalDb;

    @Before
    public void setUp() throws Exception {
        appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        appDb = appContext.getDatabasePath(LIME.DATABASE_NAME);
        appDbWal = new File(appDb.getPath() + "-wal");
        appDbShm = new File(appDb.getPath() + "-shm");
        appDbJournal = appContext.getDatabasePath(LIME.DATABASE_JOURNAL);

        closeCurrentDatabase();
        hadOriginalDb = appDb.exists();
        if (hadOriginalDb) {
            originalDbBackup = new File(appContext.getCacheDir(), "lime_db_105_original_backup.db");
            copyFile(appDb, originalDbBackup);
        }
        deleteAppDatabaseFiles();
    }

    @After
    public void tearDown() throws Exception {
        closeCurrentDatabase();
        deleteAppDatabaseFiles();
        if (hadOriginalDb && originalDbBackup != null && originalDbBackup.exists()) {
            copyFile(originalDbBackup, appDb);
            originalDbBackup.delete();
        }
    }

    @Test
    public void freshInstallCopies105Seed() throws Exception {
        LimeDB db = new LimeDB(appContext);
        db.close();

        assertEquals(105, queryUserVersion());
        assertEquals("bundled lime.db is a schema-only IM seed", 0,
                queryInt("SELECT COUNT(*) FROM im WHERE code NOT IN ('emoji', 'dictionary')"));
        assertCj4SchemaExists();
    }

    @Test
    public void openingVersion102DatabaseUpgradesIt() throws Exception {
        replaceAppDatabaseWith(createSeedVariant("lime_102_no_emoji.db", 102, true, false));

        LimeDB db = new LimeDB(appContext);
        db.close();

        assertEquals(105, queryUserVersion());
        assertCj4SchemaExists();
    }

    @Test
    public void openingVersion103DatabaseUpgradesIt() throws Exception {
        replaceAppDatabaseWith(createSeedVariant("lime_103_no_emoji.db", 103, true, false));

        LimeDB db = new LimeDB(appContext);
        db.close();

        assertEquals(105, queryUserVersion());
        assertCj4SchemaExists();
    }

    @Test
    public void openingDatabaseRemovesStaleCj4KeyboardRow() throws Exception {
        File dbFile = createSeedVariant("lime_104_stale_cj4_keyboard.db", 104, false, false);
        SQLiteDatabase writable = SQLiteDatabase.openDatabase(dbFile.getPath(), null, SQLiteDatabase.OPEN_READWRITE);
        try {
            writable.execSQL(
                    "INSERT OR REPLACE INTO keyboard " +
                            "(code, name, desc, type, image, imkb, imshiftkb, engkb, engshiftkb, " +
                            "symbolkb, symbolshiftkb, defaultkb, defaultshiftkb, extendedkb, extendedshiftkb, disable) " +
                            "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                    new Object[]{
                            LIME.DB_TABLE_CJ4, "四碼倉頡", "四碼倉頡輸入法鍵盤", "phone", "cj_keyboard_preview",
                            "lime_cj", "lime_cj_shift", "lime", "lime_shift", "symbols", "symbols_shift",
                            "", "", "lime_cj_number", "lime_cj_number_shift", "false"
                    });
        } finally {
            writable.close();
        }
        replaceAppDatabaseWith(dbFile);

        LimeDB db = new LimeDB(appContext);
        db.ensureCurrentDatabase();
        db.close();

        assertCj4SchemaExists();
    }

    @Test
    public void restoreOldBackupRunsUpgradeRepair() throws Exception {
        File oldDb = createSeedVariant("lime_restore_102_no_emoji.db", 102, true, false);
        File restoreZip = new File(appContext.getCacheDir(), "lime_restore_102_no_emoji.zip");
        createDatabaseRestoreZip(oldDb, restoreZip);

        DBServer.getInstance(appContext).restoreDatabase(restoreZip.getPath());

        assertEquals(105, queryUserVersion());
        assertCj4SchemaExists();
    }

    @Test
    public void restoreVersion101BackupRunsFullUpgrade() throws Exception {
        File oldDb = createSeedVariant("lime_restore_101_no_emoji.db", 101, true, false);
        File restoreZip = new File(appContext.getCacheDir(), "lime_restore_101_no_emoji.zip");
        createDatabaseRestoreZip(oldDb, restoreZip);

        DBServer.getInstance(appContext).restoreDatabase(restoreZip.getPath());

        assertEquals(105, queryUserVersion());
        assertCj4SchemaExists();
    }

    @Test
    public void restoreOldBackupWithStaleEmojiFtsSchemaRemovesIt() throws Exception {
        File oldDb = createLegacyDbWithStaleEmojiFtsSchema("lime_restore_102_stale_emoji_fts.db", 102);
        File restoreZip = new File(appContext.getCacheDir(), "lime_restore_102_stale_emoji_fts.zip");
        createDatabaseRestoreZip(oldDb, restoreZip);

        DBServer.getInstance(appContext).restoreDatabase(restoreZip.getPath());

        assertEquals(105, queryUserVersion());
        assertCj4SchemaExists();
        assertEquals("nothing can read a table of FTS5", 0, queryInt("SELECT COUNT(*) FROM sqlite_master WHERE name = ?", "emoji_fts"));
    }

    @Test
    public void restoreBareLimeDbBackupMovesDatabaseIntoAndroidDatabaseFolder() throws Exception {
        File oldDb = createSeedVariant("lime_restore_bare_102_no_emoji.db", 102, true, false);
        File restoreZip = new File(appContext.getCacheDir(), "lime_restore_bare_102_no_emoji.zip");
        createDatabaseRestoreZip(oldDb, restoreZip, LIME.DATABASE_NAME);

        DBServer.getInstance(appContext).restoreDatabase(restoreZip.getPath());

        assertTrue("restored DB should exist in Android databases folder", appDb.exists());
        assertEquals(105, queryUserVersion());
        assertCj4SchemaExists();
    }

    @Test
    public void factoryResetRestores105Seed() throws Exception {
        replaceAppDatabaseWith(createSeedVariant("lime_factory_103_no_emoji.db", 103, true, false));

        LimeDB db = new LimeDB(appContext);
        db.restoredToDefault();
        db.close();

        assertEquals(105, queryUserVersion());
        assertEquals("factory reset restores the schema-only IM seed", 0,
                queryInt("SELECT COUNT(*) FROM im WHERE code NOT IN ('emoji', 'dictionary')"));
        assertCj4SchemaExists();
    }

    private static List<String> panel(LimeDB db, String word) {
        return words(db.searchEmoji(word, LimeDB.EmojiLocale.TW, 200));
    }

    /** The counts are from LIME 6. The emoji themselves come from lime-core, and the tables of LIME 6 stay for a return to it. */
    @Test
    public void anUpdateAndARestoreKeepTheCountsOfTheEmoji() throws Exception {
        File old = createSeedVariant("lime_emoji_6138.db", 105, false, false), backup = new File(appContext.getCacheDir(), "lime_emoji_6138.zip");
        try (SQLiteDatabase file = SQLiteDatabase.openDatabase(old.getPath(), null, SQLiteDatabase.OPEN_READWRITE)) {
            file.execSQL("DROP TABLE IF EXISTS emoji_data");
            file.execSQL("CREATE TABLE emoji_data (value TEXT PRIMARY KEY)");
            file.execSQL("INSERT INTO emoji_data(value) VALUES('😀')");
            file.execSQL("CREATE TABLE IF NOT EXISTS emoji_user (value TEXT PRIMARY KEY REFERENCES emoji_data(value), last_used INTEGER, use_count INTEGER NOT NULL DEFAULT 0)");
            file.execSQL("INSERT OR REPLACE INTO emoji_user(value, use_count, last_used) VALUES('😀', 7, 1000), ('❤️', 3, 2000)");
        }
        createDatabaseRestoreZip(old, backup);
        replaceAppDatabaseWith(old);
        LimeDB db = new LimeDB(appContext);
        assertEquals(Arrays.asList("❤️", "😀"), words(db.loadRecentEmoji(8)));
        db.close();
        assertOldCounts();

        deleteAppDatabaseFiles();
        DBServer.getInstance(appContext).restoreDatabase(backup.getPath());
        assertTrue(backup.delete());
        assertOldCounts();
    }

    private void assertOldCounts() {
        assertEquals(1, queryInt("SELECT COUNT(*) FROM emoji_user WHERE value = '😀' AND use_count = 7 AND last_used = 1000"));
        assertEquals(1, queryInt("SELECT COUNT(*) FROM emoji_user WHERE value = '❤️' AND use_count = 3 AND last_used = 2000"));
        assertEquals(1, queryInt("SELECT COUNT(*) FROM emoji_data"));
    }

    /** lime-core has 繁簡 and the emoji. An update deletes what LIME 6 made. */
    @Test
    public void theAppHasNoSecondDatabaseForHanAndEmoji() throws Exception {
        String[] names = {"emoji.db", "hanconvertv2.db", "hanconvert.db"};
        for (String name : names) SQLiteDatabase.openOrCreateDatabase(appContext.getDatabasePath(name), null).close();
        LimeDB db = new LimeDB(appContext);
        db.ensureCurrentDatabase();
        assertEquals("发", db.hanConvert("發", 1));
        assertFalse(db.findEmojiForCandidate("飛機", LimeDB.EmojiLocale.TW, 8).isEmpty());
        db.close();
        for (String name : names) assertFalse(name, appContext.getDatabasePath(name).exists());
        for (String name : new String[]{"emoji", "hanconvertv2"}) {
            assertEquals(name, 0, appContext.getResources().getIdentifier(name, "raw", appContext.getPackageName()));
        }
    }

    @Test
    public void licensesOfTheEmojiAreInTheApp() throws Exception {
        StringBuilder text = new StringBuilder();
        try (InputStream input = appContext.getAssets().open("licenses/emoji.txt")) {
            java.io.Reader reader = new java.io.InputStreamReader(input, StandardCharsets.UTF_8);
            for (int c = reader.read(); c >= 0; c = reader.read()) text.append((char) c);
        }
        for (String part : new String[]{"UNICODE LICENSE V3", "Copyright © 1991-2026 Unicode, Inc.", "authorization of the copyright holder.",
                "MIT License", "Copyright (c) 2017-2019 Miles Johnson", "OUT OF OR IN CONNECTION WITH THE SOFTWARE"}) {
            assertTrue(part, text.indexOf(part) >= 0);
        }
    }

    private static List<String> words(List<Mapping> mappings) {
        List<String> words = new ArrayList<>();
        for (Mapping mapping : mappings) words.add(mapping.getWord());
        return words;
    }

    private void assertCj4SchemaExists() {
        assertEquals(1, queryInt("SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = ?", LIME.DB_TABLE_CJ4));
        assertEquals(1, queryInt("SELECT COUNT(*) FROM sqlite_master WHERE type = 'index' AND name = ?", "cj4_idx_code"));
        assertEquals(0, queryInt("SELECT COUNT(*) FROM keyboard WHERE code = ?", LIME.DB_TABLE_CJ4));
        assertEquals(1, queryInt("SELECT COUNT(*) FROM keyboard WHERE code = ? AND imkb = ?",
                LIME.DB_TABLE_CJ, "lime_cj"));
    }

    private File createSeedVariant(String name, int userVersion, boolean dropEmojiSchema, boolean forceOldEmojiVersion)
            throws Exception {
        File dbFile = new File(appContext.getFilesDir(), name);
        copyLime6SeedToFile(dbFile);

        SQLiteDatabase db = SQLiteDatabase.openDatabase(dbFile.getPath(), null, SQLiteDatabase.OPEN_READWRITE);
        try {
            if (dropEmojiSchema) {
                // Drop the FTS4 virtual table properly so SQLite removes its shadow
                // tables and their auto-indexes; deleting sqlite_master rows by name
                // pattern misses sqlite_autoindex_* and orphans them -> malformed db.
                db.execSQL("DROP TABLE IF EXISTS emoji_fts");
                db.execSQL("DROP TABLE IF EXISTS emoji_user");
                db.execSQL("DROP TABLE IF EXISTS emoji_data");
                db.execSQL("DELETE FROM im WHERE code = ?", new Object[]{"emoji"});
            }
            if (forceOldEmojiVersion) {
                db.execSQL("UPDATE im SET desc = ? WHERE code = ?", new Object[]{"0.0", "emoji"});
            }
            db.setVersion(userVersion);
        } finally {
            db.close();
        }
        return dbFile;
    }

    private File createLegacyDbWithStaleEmojiFtsSchema(String name, int userVersion) {
        File dbFile = new File(appContext.getFilesDir(), name);
        if (dbFile.exists()) {
            dbFile.delete();
        }
        SQLiteDatabase db = SQLiteDatabase.openOrCreateDatabase(dbFile, null);
        try {
            db.execSQL("CREATE TABLE im (" +
                    "_id INTEGER PRIMARY KEY AUTOINCREMENT, " +
                    "code TEXT, title TEXT, desc TEXT, keyboard TEXT, disable TEXT, " +
                    "selkey TEXT, endkey TEXT, spacestyle TEXT)");
            db.execSQL("CREATE TABLE keyboard (" +
                    "_id INTEGER PRIMARY KEY AUTOINCREMENT, " +
                    "code TEXT, name TEXT, desc TEXT, type TEXT, image TEXT, " +
                    "imkb TEXT, imshiftkb TEXT, engkb TEXT, engshiftkb TEXT, " +
                    "symbolkb TEXT, symbolshiftkb TEXT, defaultkb TEXT, defaultshiftkb TEXT, " +
                    "extendedkb TEXT, extendedshiftkb TEXT, disable TEXT)");
            db.execSQL("INSERT INTO keyboard " +
                    "(code, name, desc, type, image, imkb, imshiftkb, engkb, engshiftkb, " +
                    "symbolkb, symbolshiftkb, defaultkb, defaultshiftkb, extendedkb, extendedshiftkb, disable) " +
                    "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                    new Object[]{
                            LIME.DB_TABLE_CJ, "倉頡", "倉頡建盤", "phone", "cj_keyboard_preview",
                            "lime_cj", "lime_cj_shift", "lime_abc", "lime_abc_shift",
                            "symbols", "symbols_shift", "lime", "lime_shift", "lime", "lime_shift", ""
                    });
            // Every version of LIME had these. A restore refuses a file without them.
            db.execSQL("CREATE TABLE related (" +
                    "_id INTEGER PRIMARY KEY AUTOINCREMENT, pword TEXT, cword TEXT, score INTEGER)");
            db.execSQL("CREATE TABLE custom (" +
                    "_id INTEGER PRIMARY KEY AUTOINCREMENT, code TEXT, code3r TEXT, word TEXT, " +
                    "related TEXT, score INTEGER)");
            insertStaleEmojiFtsSchema(db);
            db.setVersion(userVersion);
        } finally {
            db.close();
        }
        return dbFile;
    }

    private void insertStaleEmojiFtsSchema(SQLiteDatabase db) {
        db.execSQL("PRAGMA writable_schema=ON");
        try {
            db.execSQL("INSERT INTO sqlite_master(type, name, tbl_name, rootpage, sql) " +
                    "VALUES('table', 'emoji_fts', 'emoji_fts', 0, " +
                    "'CREATE VIRTUAL TABLE emoji_fts USING fts5(" +
                    "name_en, name_tw, tags_en, tags_tw, " +
                    "content=''emoji_data'', content_rowid=''rowid'', " +
                    "tokenize=''unicode61 remove_diacritics 1'')')");
        } finally {
            db.execSQL("PRAGMA writable_schema=OFF");
        }
    }

    private void replaceAppDatabaseWith(File source) throws Exception {
        closeCurrentDatabase();
        deleteAppDatabaseFiles();
        copyFile(source, appDb);
    }

    private void closeCurrentDatabase() {
        try {
            LimeDB db = new LimeDB(appContext);
            db.close();
        } catch (Exception ignored) {
            // Best-effort close before replacing the database file under test.
        }
    }

    private void deleteAppDatabaseFiles() {
        appDb.delete();
        appDbWal.delete();
        appDbShm.delete();
        appDbJournal.delete();
    }

    private void copyLime6SeedToFile(File target) throws IOException {
        try (InputStream input = Lime6Seed.open(); OutputStream output = new FileOutputStream(target)) {
            byte[] buffer = new byte[8192];
            for (int read; (read = input.read(buffer)) != -1; ) output.write(buffer, 0, read);
        }
    }

    private void copyRawResourceToFile(int rawResourceId, File target) throws IOException {
        InputStream input = appContext.getResources().openRawResource(rawResourceId);
        try {
            OutputStream output = new FileOutputStream(target);
            try {
                byte[] buffer = new byte[8192];
                int read;
                while ((read = input.read(buffer)) != -1) {
                    output.write(buffer, 0, read);
                }
            } finally {
                output.close();
            }
        } finally {
            input.close();
        }
    }

    private void copyFile(File source, File target) throws IOException {
        File parent = target.getParentFile();
        if (parent != null) {
            parent.mkdirs();
        }
        InputStream input = new FileInputStream(source);
        try {
            OutputStream output = new FileOutputStream(target);
            try {
                byte[] buffer = new byte[8192];
                int read;
                while ((read = input.read(buffer)) != -1) {
                    output.write(buffer, 0, read);
                }
            } finally {
                output.close();
            }
        } finally {
            input.close();
        }
    }

    private void createDatabaseRestoreZip(File dbFile, File zipFile) throws IOException {
        createDatabaseRestoreZip(dbFile, zipFile, "databases/" + LIME.DATABASE_NAME);
    }

    private void createDatabaseRestoreZip(File dbFile, File zipFile, String entryName) throws IOException {
        ZipOutputStream zip = new ZipOutputStream(new FileOutputStream(zipFile));
        try {
            zip.putNextEntry(new ZipEntry(entryName));
            InputStream input = new FileInputStream(dbFile);
            try {
                byte[] buffer = new byte[8192];
                int read;
                while ((read = input.read(buffer)) != -1) {
                    zip.write(buffer, 0, read);
                }
            } finally {
                input.close();
            }
            zip.closeEntry();
        } finally {
            zip.close();
        }
    }

    private int queryUserVersion() {
        return queryInt("PRAGMA user_version");
    }

    private int queryInt(String sql, String... args) {
        Cursor cursor = null;
        SQLiteDatabase db = SQLiteDatabase.openDatabase(appDb.getPath(), null, SQLiteDatabase.OPEN_READONLY);
        try {
            cursor = db.rawQuery(sql, args);
            assertTrue(cursor.moveToFirst());
            return cursor.getInt(0);
        } finally {
            if (cursor != null) {
                cursor.close();
            }
            db.close();
        }
    }

    private String queryString(String sql, String... args) {
        Cursor cursor = null;
        SQLiteDatabase db = SQLiteDatabase.openDatabase(appDb.getPath(), null, SQLiteDatabase.OPEN_READONLY);
        try {
            cursor = db.rawQuery(sql, args);
            assertTrue(cursor.moveToFirst());
            return cursor.getString(0);
        } finally {
            if (cursor != null) {
                cursor.close();
            }
            db.close();
        }
    }

    // ---- Scored English dictionary through the LIME 7 first start ----

    @Test
    public void freshInstallImportsScoredDictionaryFromPayload() throws Exception {
        List<String> expected = suppliedDictionaryRows();
        LimeDB db = new LimeDB(appContext);
        try {
            db.prepareModel();
            assertTrue(db.runFirstStart());
        } finally {
            db.close();
        }

        assertTrue("first start must import supplied English words", !expected.isEmpty()
                && queryInt("SELECT COUNT(*) FROM dictionary") > 0);
        assertEquals(expected, queryStrings(
                "SELECT word||':'||basescore||':'||score FROM dictionary ORDER BY word"));
        assertEquals(suppliedWordsVersion(), queryInt(
                "SELECT CAST(value AS INTEGER) FROM metadata WHERE key='words_data'"));
    }

    @Test
    public void openingLegacyFtsDictionaryRebuildsScoredTable() throws Exception {
        List<String> expected = suppliedDictionaryRows();
        File fixture = createLegacyFtsDictionaryFixture("lime_legacy_fts_dictionary.db");
        SQLiteDatabase seeded = SQLiteDatabase.openDatabase(fixture.getPath(), null, SQLiteDatabase.OPEN_READWRITE);
        try {
            seeded.execSQL("INSERT INTO related(pword,cword,score,basescore) VALUES('zz-personal','zz-learned',7,0)");
        } finally {
            seeded.close();
        }
        replaceAppDatabaseWith(fixture);

        LimeDB db = new LimeDB(appContext);
        List<String> keyboardBefore = queryStrings("SELECT code||':'||name FROM keyboard ORDER BY code");
        List<String> learnedPairBefore = queryStrings(
                "SELECT pword||':'||cword||':'||score FROM related WHERE pword='zz-personal' ORDER BY cword");
        try {
            db.prepareModel();
            assertTrue(db.runFirstStart());
        } finally {
            db.close();
        }

        assertTrue("first start must replace legacy FTS with supplied English words", !expected.isEmpty()
                && queryInt("SELECT COUNT(*) FROM dictionary") > 0);
        assertTrue(dictionaryHasColumn("basescore") && dictionaryHasColumn("score"));
        assertEquals(expected, queryStrings(
                "SELECT word||':'||basescore||':'||score FROM dictionary ORDER BY word"));
        assertEquals(keyboardBefore, queryStrings("SELECT code||':'||name FROM keyboard ORDER BY code"));
        assertEquals(learnedPairBefore, queryStrings(
                "SELECT pword||':'||cword||':'||score FROM related WHERE pword='zz-personal' ORDER BY cword"));
    }

    @Test
    public void updatingLime6FullDictionaryKeepsRowsAndRaisedScores() throws Exception {
        List<String> suppliedRows = suppliedDictionaryRows();
        assertTrue("test model must contain supplied English words", !suppliedRows.isEmpty());
        String learnedWord = suppliedRows.get(0).substring(0, suppliedRows.get(0).indexOf(':'));
        File fixture = new File(appContext.getFilesDir(), "lime6_full_dictionary.db");
        copyLime6SeedToFile(fixture);
        SQLiteDatabase old = SQLiteDatabase.openDatabase(fixture.getPath(), null, SQLiteDatabase.OPEN_READWRITE);
        try {
            old.execSQL("DROP TABLE IF EXISTS dictionary");
            old.execSQL("CREATE TABLE dictionary(word TEXT PRIMARY KEY,basescore INTEGER NOT NULL,score INTEGER NOT NULL)");
            old.beginTransaction();
            try {
                for (String row : suppliedRows) {
                    String[] fields = row.split(":", 3);
                    old.execSQL("INSERT INTO dictionary(word,basescore,score) VALUES(?,?,0)",
                            new Object[]{fields[0], Integer.parseInt(fields[1])});
                }
                old.execSQL("UPDATE dictionary SET score=7 WHERE word=?", new Object[]{learnedWord});
                old.execSQL("INSERT INTO dictionary(word,basescore,score) VALUES('private_lime6_word',0,2)");
                old.execSQL("DELETE FROM im WHERE code='dictionary'");
                old.setTransactionSuccessful();
            } finally {
                old.endTransaction();
            }
        } finally {
            old.close();
        }
        replaceAppDatabaseWith(fixture);

        LimeDB db = new LimeDB(appContext);
        try {
            db.prepareModel();
            assertTrue(db.runFirstStart());
        } finally {
            db.close();
        }

        assertEquals(7, queryInt("SELECT score FROM dictionary WHERE word=?", learnedWord));
        assertEquals(2, queryInt("SELECT score FROM dictionary WHERE word='private_lime6_word'"));
        assertEquals(suppliedRows.size() + 1, queryInt("SELECT COUNT(*) FROM dictionary"));
    }

    @Test
    public void secondOpenDoesNotReimportDictionary() throws Exception {
        List<String> expected = suppliedDictionaryRows();
        LimeDB first = new LimeDB(appContext);
        try {
            first.prepareModel();
            assertTrue(first.runFirstStart());
        } finally {
            first.close();
        }
        assertTrue("first start must import supplied English words", !expected.isEmpty()
                && queryInt("SELECT COUNT(*) FROM dictionary") > 0);
        String word = expected.get(0).substring(0, expected.get(0).indexOf(':'));
        LimeDB learner = new LimeDB(appContext);
        try {
            learner.recordEnglishUsage(word);
            learner.recordEnglishUsage(word);
        } finally {
            learner.close();
        }
        List<String> afterLearning = queryStrings(
                "SELECT word||':'||basescore||':'||score FROM dictionary ORDER BY word");
        int learnedScore = queryInt("SELECT score FROM dictionary WHERE word=?", word);

        LimeDB second = new LimeDB(appContext);
        try {
            second.prepareModel();
            assertTrue(second.runFirstStart());
        } finally {
            second.close();
        }

        assertEquals(afterLearning, queryStrings(
                "SELECT word||':'||basescore||':'||score FROM dictionary ORDER BY word"));
        assertEquals(2, learnedScore);
        assertEquals(learnedScore, queryInt("SELECT score FROM dictionary WHERE word=?", word));
        assertEquals(suppliedWordsVersion(), queryInt(
                "SELECT CAST(value AS INTEGER) FROM metadata WHERE key='words_data'"));
    }

    @Test
    public void recordEnglishUsageIncrementsScore() throws Exception {
        LimeDB db = new LimeDB(appContext);
        try {
            // pick a word that exists in the payload
            String word = queryString("SELECT word FROM dictionary LIMIT 1");
            int before = queryInt("SELECT score FROM dictionary WHERE word = ?", word);
            db.recordEnglishUsage(word);
            int after = queryInt("SELECT score FROM dictionary WHERE word = ?", word);
            assertEquals(before + 1, after);
            // unknown word is a no-op (UPDATE-only)
            db.recordEnglishUsage("zzqqxx_not_a_word");
        } finally {
            db.close();
        }
    }

    @Test
    public void englishUserScoreTakesPriorityOverBaseScoreLikeChineseIm() throws Exception {
        LimeDB db = new LimeDB(appContext);
        db.close();

        SQLiteDatabase writable = SQLiteDatabase.openDatabase(
                appDb.getPath(), null, SQLiteDatabase.OPEN_READWRITE);
        try {
            writable.execSQL("INSERT OR REPLACE INTO dictionary(word, basescore, score) VALUES(?, ?, ?)",
                    new Object[]{"zzalignlearned", 0, 1});
            writable.execSQL("INSERT OR REPLACE INTO dictionary(word, basescore, score) VALUES(?, ?, ?)",
                    new Object[]{"zzalignpopular", 10000, 0});
        } finally {
            writable.close();
        }

        LimeDB reopened = new LimeDB(appContext);
        try {
            assertEquals("zzalignlearned", reopened.getEnglishSuggestions("zzalign").get(0));
        } finally {
            reopened.close();
        }
    }

    private List<String> suppliedDictionaryRows() throws Exception {
        File source = new File(appContext.getCacheDir(), "lime_supplied_words_test.db");
        try (InputStream input = appContext.getAssets().open("lime.db");
             OutputStream output = new FileOutputStream(source)) {
            byte[] buffer = new byte[65536];
            int read;
            while ((read = input.read(buffer)) != -1) output.write(buffer, 0, read);
        }
        List<String> rows = new ArrayList<>();
        SQLiteDatabase supplied = SQLiteDatabase.openDatabase(source.getPath(), null, SQLiteDatabase.OPEN_READONLY);
        try {
            if (queryInt(supplied, "SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name='dictionary'") == 0) {
                return rows;
            }
            Cursor cursor = supplied.rawQuery("SELECT word||':'||basescore||':0' FROM dictionary ORDER BY word", null);
            try {
                while (cursor.moveToNext()) rows.add(cursor.getString(0));
            } finally {
                cursor.close();
            }
        } finally {
            supplied.close();
            source.delete();
        }
        return rows;
    }

    private int suppliedWordsVersion() throws Exception {
        File source = new File(appContext.getCacheDir(), "lime_supplied_words_version.db");
        try (InputStream input = appContext.getAssets().open("lime.db");
             OutputStream output = new FileOutputStream(source)) {
            byte[] buffer = new byte[65536];
            int read;
            while ((read = input.read(buffer)) != -1) output.write(buffer, 0, read);
        }
        SQLiteDatabase supplied = SQLiteDatabase.openDatabase(source.getPath(), null, SQLiteDatabase.OPEN_READONLY);
        try {
            return queryInt(supplied, "SELECT CAST(value AS INTEGER) FROM metadata WHERE key='words_data'");
        } finally {
            supplied.close();
            source.delete();
        }
    }

    private int queryInt(SQLiteDatabase database, String sql, String... args) {
        try (Cursor cursor = database.rawQuery(sql, args)) {
            assertTrue(cursor.moveToFirst());
            return cursor.getInt(0);
        }
    }

    private List<String> queryStrings(String sql, String... args) {
        List<String> rows = new ArrayList<>();
        try (SQLiteDatabase database = SQLiteDatabase.openDatabase(appDb.getPath(), null, SQLiteDatabase.OPEN_READONLY);
             Cursor cursor = database.rawQuery(sql, args)) {
            while (cursor.moveToNext()) rows.add(cursor.getString(0));
        }
        return rows;
    }

    private boolean dictionaryHasColumn(String column) {
        SQLiteDatabase db = SQLiteDatabase.openDatabase(appDb.getPath(), null, SQLiteDatabase.OPEN_READONLY);
        Cursor c = null;
        try {
            c = db.rawQuery("PRAGMA table_info(dictionary)", null);
            int nameIdx = c.getColumnIndex("name");
            while (c.moveToNext()) {
                if (column.equals(c.getString(nameIdx))) return true;
            }
            return false;
        } finally {
            if (c != null) c.close();
            db.close();
        }
    }

    /** A seed copy whose scored dictionary is replaced by a populated legacy fts3 table. */
    private File createLegacyFtsDictionaryFixture(String name) throws Exception {
        File dbFile = new File(appContext.getFilesDir(), name);
        copyLime6SeedToFile(dbFile);
        SQLiteDatabase db = SQLiteDatabase.openDatabase(dbFile.getPath(), null, SQLiteDatabase.OPEN_READWRITE);
        try {
            db.execSQL("DROP TABLE IF EXISTS dictionary");
            db.execSQL("CREATE VIRTUAL TABLE dictionary USING fts3(word)");
            db.execSQL("INSERT INTO dictionary(word) VALUES ('the'),('and'),('salt'),('year')");
            db.execSQL("DELETE FROM im WHERE code='dictionary'");
        } finally {
            db.close();
        }
        return dbFile;
    }
}

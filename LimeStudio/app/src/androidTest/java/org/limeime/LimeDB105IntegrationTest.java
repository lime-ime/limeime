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
import android.database.sqlite.SQLiteDatabase;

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
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashSet;
import java.util.List;
import java.util.zip.ZipEntry;
import java.util.zip.ZipOutputStream;

@RunWith(AndroidJUnit4.class)
public class LimeDB105IntegrationTest {

    /** The emoji that LIME 6.1.38 had. It left out the others with U+FE0F, for example ❤️. */
    private static final String OLD_EMOJI = "(instr(value, char(65039)) = 0 OR instr(value, char(8205)) > 0 OR instr(value, char(8419)) > 0)";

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
    public void freshInstallCopies105SeedAndRefreshesEmojiData() throws Exception {
        LimeDB db = new LimeDB(appContext);
        db.close();

        assertEquals(105, queryUserVersion());
        assertEquals("bundled lime.db is a schema-only IM seed", 0,
                queryInt("SELECT COUNT(*) FROM im WHERE code NOT IN ('emoji', 'dictionary')"));
        assertCj4SchemaExists();
        assertEmojiSchemaExists();
        assertEmojiDataLoaded();
    }

    @Test
    public void openingVersion102DatabaseAddsEmojiSchemaAndData() throws Exception {
        replaceAppDatabaseWith(createSeedVariant("lime_102_no_emoji.db", 102, true, false));

        LimeDB db = new LimeDB(appContext);
        db.close();

        assertEquals(105, queryUserVersion());
        assertCj4SchemaExists();
        assertEmojiSchemaExists();
        assertEmojiDataLoaded();
    }

    @Test
    public void openingVersion103DatabaseRepairsMissingEmojiSchema() throws Exception {
        replaceAppDatabaseWith(createSeedVariant("lime_103_no_emoji.db", 103, true, false));

        LimeDB db = new LimeDB(appContext);
        db.close();

        assertEquals(105, queryUserVersion());
        assertCj4SchemaExists();
        assertEmojiSchemaExists();
        assertEmojiDataLoaded();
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
    public void emojiRefreshPreservesValidUserUsageAndPrunesInvalidUsage() throws Exception {
        LimeDB db = new LimeDB(appContext);
        db.close();
        String emoji = queryString("SELECT value FROM emoji_data LIMIT 1");

        SQLiteDatabase writable = SQLiteDatabase.openDatabase(appDb.getPath(), null, SQLiteDatabase.OPEN_READWRITE);
        try {
            writable.execSQL("UPDATE im SET desc = ? WHERE code = ?", new Object[]{"0.0", "emoji"});
            writable.execSQL(
                    "INSERT OR REPLACE INTO emoji_user(value, use_count, last_used) VALUES(?, ?, ?)",
                    new Object[]{emoji, 7, 1000});
            writable.execSQL(
                    "INSERT OR REPLACE INTO emoji_user(value, use_count, last_used) VALUES(?, ?, ?)",
                    new Object[]{"not-an-emoji", 3, 1000});
        } finally {
            writable.close();
        }

        LimeDB reopened = new LimeDB(appContext);
        reopened.close();

        assertEquals(7, queryInt("SELECT use_count FROM emoji_user WHERE value = ?", emoji));
        assertEquals(0, queryInt("SELECT COUNT(*) FROM emoji_user WHERE value = ?", "not-an-emoji"));
        assertEmojiDataLoaded();
    }

    @Test
    public void restoreOldBackupRunsUpgradeRepairAndEmojiRefresh() throws Exception {
        File oldDb = createSeedVariant("lime_restore_102_no_emoji.db", 102, true, false);
        File restoreZip = new File(appContext.getCacheDir(), "lime_restore_102_no_emoji.zip");
        createDatabaseRestoreZip(oldDb, restoreZip);

        DBServer.getInstance(appContext).restoreDatabase(restoreZip.getPath());

        assertEquals(105, queryUserVersion());
        assertCj4SchemaExists();
        assertEmojiSchemaExists();
        assertEmojiDataLoaded();
    }

    @Test
    public void restoreVersion101BackupRunsFullUpgradeAndEmojiRefresh() throws Exception {
        File oldDb = createSeedVariant("lime_restore_101_no_emoji.db", 101, true, false);
        File restoreZip = new File(appContext.getCacheDir(), "lime_restore_101_no_emoji.zip");
        createDatabaseRestoreZip(oldDb, restoreZip);

        DBServer.getInstance(appContext).restoreDatabase(restoreZip.getPath());

        assertEquals(105, queryUserVersion());
        assertCj4SchemaExists();
        assertEmojiSchemaExists();
        assertEmojiDataLoaded();
    }

    @Test
    public void restoreOldBackupWithStaleEmojiFtsSchemaRecreatesEmojiFts() throws Exception {
        File oldDb = createLegacyDbWithStaleEmojiFtsSchema("lime_restore_102_stale_emoji_fts.db", 102);
        File restoreZip = new File(appContext.getCacheDir(), "lime_restore_102_stale_emoji_fts.zip");
        createDatabaseRestoreZip(oldDb, restoreZip);

        DBServer.getInstance(appContext).restoreDatabase(restoreZip.getPath());

        assertEquals(105, queryUserVersion());
        assertCj4SchemaExists();
        assertEmojiSchemaExists();
        assertEmojiDataLoaded();
        String emojiFtsSql = queryString("SELECT sql FROM sqlite_master WHERE name = ?", "emoji_fts").toLowerCase();
        assertTrue("emoji_fts should be recreated as Android platform FTS4",
                emojiFtsSql.contains("using fts4"));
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
        assertEmojiSchemaExists();
        assertEmojiDataLoaded();
    }

    @Test
    public void factoryResetRestores105SeedAndEmojiData() throws Exception {
        replaceAppDatabaseWith(createSeedVariant("lime_factory_103_no_emoji.db", 103, true, false));

        LimeDB db = new LimeDB(appContext);
        db.restoredToDefault();
        db.close();

        assertEquals(105, queryUserVersion());
        assertEquals("factory reset restores the schema-only IM seed", 0,
                queryInt("SELECT COUNT(*) FROM im WHERE code NOT IN ('emoji', 'dictionary')"));
        assertCj4SchemaExists();
        assertEmojiSchemaExists();
        assertEmojiDataLoaded();
    }

    @Test
    public void secondOpenDoesNotDuplicateEmojiImRows() throws Exception {
        LimeDB db = new LimeDB(appContext);
        db.close();
        int emojiImRowsAfterFirstOpen = queryInt("SELECT COUNT(*) FROM im WHERE code = ?", "emoji");
        int emojiDataRowsAfterFirstOpen = queryInt("SELECT COUNT(*) FROM emoji_data");

        LimeDB reopened = new LimeDB(appContext);
        reopened.close();

        assertEquals(emojiImRowsAfterFirstOpen, queryInt("SELECT COUNT(*) FROM im WHERE code = ?", "emoji"));
        assertEquals(emojiDataRowsAfterFirstOpen, queryInt("SELECT COUNT(*) FROM emoji_data"));
    }

    /** LimeDBTest.testEmojiFileHasEveryEmoji has the same numbers on the iPhone. */
    @Test
    public void emojiFileHasEveryEmoji() throws Exception {
        new LimeDB(appContext).close();
        assertEquals(1914, queryInt("SELECT COUNT(*) FROM emoji_data"));
        assertEquals("the same emoji with and without U+FE0F", 1914,
                queryInt("SELECT COUNT(DISTINCT replace(value, char(65039), '')) FROM emoji_data"));

        MessageDigest digest = MessageDigest.getInstance("SHA-256");
        // Without the names, which come last in tags_tw. char(57344) is their mark.
        List<String> rows = queryStrings("SELECT value||'|'||cp||'|'||group_name||'|'||subgroup||'|'||sort_order||'|'||name_en||'|'||name_tw" +
                "||'|'||tags_en||'|'||substr(tags_tw,1,instr(tags_tw||'|'||char(57344),'|'||char(57344))-1)||'|'||CAST(ROUND(version*10) AS INTEGER) FROM emoji_data WHERE " + OLD_EMOJI + " ORDER BY sort_order");
        assertEquals(1707, rows.size());
        StringBuilder hex = new StringBuilder();
        for (byte b : digest.digest(String.join("\n", rows).getBytes(StandardCharsets.UTF_8))) hex.append(String.format("%02x", b));
        assertEquals("a row of LIME 6.1.38 changed", "542556c39cabbc3e2b0149c563e2c76236f8c59d69d301bfc2ae2d5692ccea7c", hex.toString());
    }

    @Test
    public void searchAndPanelShowEmojiWithVariationSelector() {
        LimeDB db = new LimeDB(appContext);
        String[][] expected = {{"愛心", "❤️"}, {"太陽", "☀️"}, {"飛機", "✈️"}, {"heart", "❤️"}, {"sun", "☀️"}};
        for (String[] pair : expected) {
            List<String> found = words(db.searchEmoji(pair[0], LimeDB.EmojiLocale.TW, 80));
            assertTrue(pair[0] + " gives " + found, found.contains(pair[1]));
        }
        assertEquals("✈️", db.findEmojiForCandidate("airplane", LimeDB.EmojiLocale.EN, 8).get(0).getWord());

        List<String> panel = new ArrayList<>();
        for (List<String> page : db.loadEmojiCategoryPages()) panel.addAll(page);
        assertEquals(1914, panel.size());
        assertEquals("an emoji appears two times", 1914, new HashSet<>(panel).size());
        assertTrue(panel.containsAll(Arrays.asList("❤️", "☀️", "✈️", "☎️", "✏️")));
        db.close();
    }

    /** LimeDBTest.testEmojiOfTheWholeWordComeFirst has the same lists on iOS. */
    @Test
    public void emojiOfTheWholeWordComeFirst() {
        LimeDB db = new LimeDB(appContext);
        assertEquals(Arrays.asList("💓", "❤️", "🤎", "🩶", "🤍", "🫰", "🫶", "🥰"), bar(db, "愛心"));
        assertEquals(Arrays.asList("😎", "☀️", "🌞", "🕶️", "😳", "👵", "🧑‍🚀", "👨‍🚀"), bar(db, "太陽"));
        assertEquals(Arrays.asList("🧑‍✈️", "✈️", "🛫", "🛬", "😘", "👨‍✈️", "👩‍✈️", "🕊️"), bar(db, "飛機"));
        // No emoji has the whole word: those of 愛, as before.
        assertEquals(bar(db, "愛"), bar(db, "愛的人"));
        assertEquals(Arrays.asList("🥰", "😍", "😘", "😗", "😳", "💌", "💘", "💝"), bar(db, "愛"));
        // English has only the whole word.
        assertEquals(Arrays.asList("✈️", "🛩️", "🛫", "🛬"), words(db.findEmojiForCandidate("airplane", LimeDB.EmojiLocale.EN, 8)));
        db.close();
    }

    /** The last used emoji leads its own group. One of the first character never passes the whole word. */
    @Test
    public void usedEmojiStaysInItsGroup() {
        LimeDB db = new LimeDB(appContext);
        db.recordEmojiUsage("🕊️", 3000);
        assertEquals(Arrays.asList("🧑‍✈️", "✈️", "🛫", "🛬", "🕊️", "😘", "👨‍✈️", "👩‍✈️"), bar(db, "飛機"));
        db.recordEmojiUsage("🛬", 2000);
        db.recordEmojiUsage("✈️", 2500);
        assertEquals(Arrays.asList("✈️", "🛬", "🧑‍✈️", "🛫", "🕊️", "😘", "👨‍✈️", "👩‍✈️"), bar(db, "飛機"));
        db.close();
    }

    /** LimeDBTest.testNamesFindTheirFlag has the same lists on iOS. */
    @Test
    public void namesFindTheirFlag() {
        LimeDB db = new LimeDB(appContext);
        // The names of scripts/emoji_names.txt. 臺灣 is in bothFormsOfACharacterFindTheSameEmoji.
        String[][] names = {{"中華民國", "🇹🇼"}, {"韓國", "🇰🇷"}, {"大韓民國", "🇰🇷"}, {"香港", "🇭🇰"}, {"澳門", "🇲🇴"}, {"俄國", "🇷🇺"},
                {"澳大利亞", "🇦🇺"}, {"祕魯", "🇵🇪"}, {"印度尼西亞", "🇮🇩"}, {"阿聯", "🇦🇪"}, {"阿聯酋", "🇦🇪"}, {"教廷", "🇻🇦"},
                {"歐洲聯盟", "🇪🇺"}, {"波赫", "🇧🇦"}, {"塞普勒斯", "🇨🇾"}, {"巴紐", "🇵🇬"}, {"衣索匹亞", "🇪🇹"}, {"賽席爾", "🇸🇨"}};
        for (String[] name : names) {
            assertEquals(name[0], Arrays.asList(name[1]), panel(db, name[0]));
            assertEquals(name[0], name[1], bar(db, name[0]).get(0));
        }
        db.close();
    }

    /** A user types a name step by step, and the first character fills the bar: a flag must not come from its names there. */
    @Test
    public void namesCountOnlyAsTheCompleteWord() {
        LimeDB db = new LimeDB(appContext);
        String[][] words = {{"韓", "🇰🇷"}, {"大", "🇰🇷"}, {"大韓", "🇰🇷"},
                {"中", "🇹🇼"}, {"中華", "🇹🇼"}, {"中心", "🇹🇼"}, {"香", "🇭🇰"}, {"香蕉", "🇭🇰"}, {"澳", "🇲🇴"}};
        for (int used = 0; used < 2; used++) {
            for (String[] word : words) {
                assertFalse(word[0] + " in the bar", bar(db, word[0]).contains(word[1]));
                assertFalse(word[0] + " in the panel", panel(db, word[0]).contains(word[1]));
            }
            for (String[] word : words) db.recordEmojiUsage(word[1], 1000);
        }
        db.close();
    }

    /** emojibase writes only 台 and 秘. */
    @Test
    public void bothFormsOfACharacterFindTheSameEmoji() {
        LimeDB db = new LimeDB(appContext);
        assertEquals(Arrays.asList("🧋", "🇹🇼"), panel(db, "臺灣"));
        assertEquals(Arrays.asList("🇵🇪"), panel(db, "祕魯"));
        for (String[] pair : new String[][]{{"臺灣", "台灣"}, {"臺北", "台北"}, {"臺中", "台中"}, {"臺幣", "台幣"},
                {"臺", "台"}, {"祕魯", "秘魯"}, {"神祕", "神秘"}, {"祕", "秘"}}) {
            assertFalse(pair[1], bar(db, pair[1]).isEmpty());
            assertEquals(pair[0], bar(db, pair[1]), bar(db, pair[0]));
            assertEquals(pair[0], panel(db, pair[1]), panel(db, pair[0]));
        }
        db.close();
    }

    private static List<String> panel(LimeDB db, String word) {
        return words(db.searchEmoji(word, LimeDB.EmojiLocale.TW, 200));
    }

    private static List<String> bar(LimeDB db, String word) {
        return words(db.findEmojiForCandidate(word, LimeDB.EmojiLocale.TW, 8));
    }

    /** ❤️ could be used before from the first page of the panel. LIME counted it, but never showed it as recent. */
    @Test
    public void updateBringsTheNewEmojiAndKeepsTheCounts() throws Exception {
        makeEmojiOfLime6138();

        LimeDB db = new LimeDB(appContext);
        assertEquals(Arrays.asList("❤️", "😀"), words(db.loadRecentEmoji(8)));
        db.close();
        assertNewEmojiAndOldCounts();
    }

    @Test
    public void restoreOfAnOlderBackupBringsTheNewEmojiAndKeepsTheCounts() throws Exception {
        makeEmojiOfLime6138();
        File backup = new File(appContext.getCacheDir(), "lime_emoji_6138.zip");
        createDatabaseRestoreZip(appDb, backup);
        deleteAppDatabaseFiles();

        DBServer.getInstance(appContext).restoreDatabase(backup.getPath());

        assertTrue(backup.delete());
        assertNewEmojiAndOldCounts();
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

    /** The database of LIME 6.1.38, closed, with two used emoji. */
    private void makeEmojiOfLime6138() {
        new LimeDB(appContext).close();
        SQLiteDatabase old = SQLiteDatabase.openDatabase(appDb.getPath(), null, SQLiteDatabase.OPEN_READWRITE);
        try {
            old.execSQL("DELETE FROM emoji_data WHERE NOT " + OLD_EMOJI);
            old.execSQL("INSERT INTO emoji_fts(emoji_fts) VALUES('rebuild')");
            old.execSQL("UPDATE im SET desc = '17.0' WHERE code = 'emoji' AND title = 'version'");
            old.execSQL("INSERT OR REPLACE INTO emoji_user(value, use_count, last_used) VALUES('😀', 7, 1000), ('❤️', 3, 2000)");
        } finally {
            old.close();
        }
        assertEquals(1707, queryInt("SELECT COUNT(*) FROM emoji_data"));
    }

    private void assertNewEmojiAndOldCounts() {
        assertEquals(1914, queryInt("SELECT COUNT(*) FROM emoji_data"));
        assertEquals(1, queryInt("SELECT COUNT(*) FROM im WHERE code = 'emoji' AND title = 'version'"));
        assertEquals(1, queryInt("SELECT COUNT(*) FROM emoji_user WHERE value = '😀' AND use_count = 7 AND last_used = 1000"));
        assertEquals(1, queryInt("SELECT COUNT(*) FROM emoji_user WHERE value = '❤️' AND use_count = 3 AND last_used = 2000"));
    }

    private static List<String> words(List<Mapping> mappings) {
        List<String> words = new ArrayList<>();
        for (Mapping mapping : mappings) words.add(mapping.getWord());
        return words;
    }

    private List<String> queryStrings(String sql) {
        List<String> values = new ArrayList<>();
        SQLiteDatabase db = SQLiteDatabase.openDatabase(appDb.getPath(), null, SQLiteDatabase.OPEN_READONLY);
        try (Cursor cursor = db.rawQuery(sql, null)) {
            while (cursor.moveToNext()) values.add(cursor.getString(0));
        } finally {
            db.close();
        }
        return values;
    }

    private void assertEmojiSchemaExists() {
        assertEquals(1, queryInt("SELECT COUNT(*) FROM sqlite_master WHERE name = ?", "emoji_data"));
        assertEquals(1, queryInt("SELECT COUNT(*) FROM sqlite_master WHERE name = ?", "emoji_user"));
        assertEquals(1, queryInt("SELECT COUNT(*) FROM sqlite_master WHERE name = ?", "emoji_fts"));
    }

    private void assertEmojiDataLoaded() {
        assertTrue("emoji.db payload must be copied into lime.db", queryInt("SELECT COUNT(*) FROM emoji_data") > 0);
        assertTrue("emoji IM rows must be rebuilt from emoji data", queryInt("SELECT COUNT(*) FROM im WHERE code = ?", "emoji") > 0);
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
        copyRawResourceToFile(R.raw.lime, dbFile);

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

    // ---- Scored English dictionary (docs/ENG_AUTO_COMPLETION.md) ----

    @Test
    public void freshInstallImportsScoredDictionaryFromPayload() throws Exception {
        LimeDB db = new LimeDB(appContext);
        db.close();

        // user_version unchanged; dictionary is the scored shape (not fts); rows imported;
        // im version row stamped.
        assertEquals(105, queryUserVersion());
        assertEquals("dictionary must be a plain (non-fts) table",
                0, queryInt("SELECT COUNT(*) FROM sqlite_master WHERE name='dictionary' "
                        + "AND sql LIKE '%USING fts%'"));
        assertTrue("scored dictionary must have basescore + score columns",
                dictionaryHasColumn("basescore") && dictionaryHasColumn("score"));
        assertTrue("dictionary rows imported from payload",
                queryInt("SELECT COUNT(*) FROM dictionary") > 0);
        assertEquals("1.0", queryString(
                "SELECT desc FROM im WHERE code='dictionary' AND title='version'"));
    }

    @Test
    public void openingLegacyFtsDictionaryRebuildsScoredTable() throws Exception {
        File fixture = createLegacyFtsDictionaryFixture("lime_legacy_fts_dictionary.db");
        replaceAppDatabaseWith(fixture);

        LimeDB db = new LimeDB(appContext);
        db.close();

        // The legacy fts3 dictionary is dropped and rebuilt as the scored table, populated.
        assertEquals(0, queryInt("SELECT COUNT(*) FROM sqlite_master WHERE name='dictionary' "
                + "AND sql LIKE '%USING fts%'"));
        assertEquals("no fts shadow tables remain", 0,
                queryInt("SELECT COUNT(*) FROM sqlite_master WHERE type='table' "
                        + "AND name LIKE 'dictionary\\_%' ESCAPE '\\'"));
        assertTrue(dictionaryHasColumn("basescore") && dictionaryHasColumn("score"));
        assertTrue("scored dictionary populated after legacy upgrade",
                queryInt("SELECT COUNT(*) FROM dictionary") > 0);
        assertEquals("1.0", queryString(
                "SELECT desc FROM im WHERE code='dictionary' AND title='version'"));
    }

    @Test
    public void secondOpenDoesNotReimportDictionary() throws Exception {
        LimeDB db1 = new LimeDB(appContext);
        db1.close();
        int rowsAfterFirst = queryInt("SELECT COUNT(*) FROM dictionary");
        int imRowsAfterFirst = queryInt(
                "SELECT COUNT(*) FROM im WHERE code='dictionary' AND title='version'");

        LimeDB db2 = new LimeDB(appContext);
        db2.close();

        assertEquals("dictionary rows unchanged on second open",
                rowsAfterFirst, queryInt("SELECT COUNT(*) FROM dictionary"));
        assertEquals("no duplicate im dictionary version row",
                imRowsAfterFirst, queryInt(
                        "SELECT COUNT(*) FROM im WHERE code='dictionary' AND title='version'"));
        assertEquals(1, imRowsAfterFirst);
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
        copyRawResourceToFile(R.raw.lime, dbFile);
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

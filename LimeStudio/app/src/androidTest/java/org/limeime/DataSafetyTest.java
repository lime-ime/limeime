package org.limeime;

import static androidx.test.espresso.Espresso.onView;
import static androidx.test.espresso.action.ViewActions.click;
import static androidx.test.espresso.action.ViewActions.replaceText;
import static androidx.test.espresso.matcher.ViewMatchers.hasDescendant;
import static androidx.test.espresso.matcher.ViewMatchers.isAssignableFrom;
import static androidx.test.espresso.matcher.RootMatchers.withDecorView;
import static androidx.test.espresso.matcher.ViewMatchers.withText;
import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertNotSame;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertThrows;
import static org.junit.Assert.fail;
import static org.junit.Assert.assertTrue;

import android.app.NotificationManager;
import android.content.ContentProvider;
import android.content.ContentResolver;
import android.content.ContentValues;
import android.content.Context;
import android.content.ContextWrapper;
import android.content.Intent;
import android.content.SharedPreferences;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import android.database.sqlite.SQLiteDatabaseLockedException;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.FileObserver;
import android.os.Looper;
import android.os.ParcelFileDescriptor;
import android.os.SystemClock;
import android.service.notification.StatusBarNotification;
import android.system.Os;
import android.util.Log;
import android.util.Pair;

import android.view.View;
import android.widget.EditText;
import android.widget.Spinner;
import android.widget.TextView;
import androidx.fragment.app.DialogFragment;
import androidx.fragment.app.Fragment;
import androidx.fragment.app.FragmentManager;
import androidx.preference.PreferenceManager;
import androidx.core.content.ContextCompat;
import androidx.test.core.app.ActivityScenario;
import androidx.test.espresso.Root;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.filters.SdkSuppress;
import androidx.test.platform.app.InstrumentationRegistry;

import org.hamcrest.Matcher;
import org.junit.After;
import org.junit.AfterClass;
import org.junit.Assume;
import org.junit.Before;
import org.junit.BeforeClass;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.limeime.data.ImConfig;
import org.limeime.data.Mapping;
import org.limeime.data.Record;
import org.limeime.data.Related;
import org.limeime.global.LIME;
import org.limeime.global.LIMEUtilities;
import org.limeime.global.PreferenceBackupAdapter;
import org.limeime.limedb.LimeDB;
import org.limeime.ui.IntentHandler;
import org.limeime.ui.LIMESettings;
import org.limeime.ui.controller.ManageImController;
import org.limeime.ui.controller.DataTask;
import org.limeime.ui.controller.SetupImController;
import org.limeime.ui.dialog.ManageImAddSheet;
import org.limeime.ui.dialog.ManageImEditSheet;
import org.limeime.ui.dialog.ManageRelatedAddSheet;
import org.limeime.ui.dialog.ManageRelatedEditSheet;
import org.limeime.ui.view.ImDetailFragment;
import org.limeime.ui.view.LIMESettingsView;
import org.limeime.ui.view.ManageImFragment;
import org.limeime.ui.view.ManageImView;
import org.limeime.ui.view.ManageRelatedFragment;
import org.limeime.ui.view.ManageRelatedView;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.RandomAccessFile;
import java.lang.reflect.Proxy;
import java.net.ServerSocket;
import java.nio.charset.Charset;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.zip.CRC32;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;
import java.util.zip.ZipOutputStream;

/**
 * Restore, backup and import must not lose the data of the user, also when the file is damaged,
 * incomplete or of the wrong kind. The number in a test name
 * groups the tests of one fault.
 *
 * <p>Every test starts with a fresh default lime.db plus a few rows "of the user". The lime.db
 * that was on the device before is put back at the end.
 */
@RunWith(AndroidJUnit4.class)
public class DataSafetyTest {

    private static final String TABLE = LIME.DB_TABLE_CUSTOM;
    private static final String RELATED = LIME.DB_TABLE_RELATED;
    private static final String MAPPING_COLUMNS =
            "(_id integer primary key autoincrement, code text, code3r text, word text,"
                    + " related text, score integer, basescore integer)";
    private static final String IM_COLUMNS =
            "(_id integer primary key autoincrement, code text, title text, desc text,"
                    + " keyboard text, disable boolean, selkey text, endkey text, spacestyle text)";

    private static byte[] savedDatabase;

    private Context context;
    private DBServer server;
    private LimeDB datasource;
    private SetupImController controller;
    private RecordingView view;
    private File dir;

    // ---------------------------------------------------------------- set up

    @BeforeClass
    public static void saveDatabase() throws Exception {
        Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB datasource = DBServer.getInstance(context).datasource;
        datasource.holdDBConnection();
        datasource.close();
        File live = context.getDatabasePath(LIME.DATABASE_NAME);
        savedDatabase = live.exists() ? readFile(live) : null;
        datasource.unHoldDBConnection();
        datasource.openDBConnection(true);
    }

    @AfterClass
    public static void putDatabaseBack() throws Exception {
        Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        replaceLive(context, DBServer.getInstance(context).datasource, savedDatabase);
        SearchServer.resetCache(true);
    }

    @Before
    public void setUp() throws Exception {
        context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        server = DBServer.getInstance(context);
        datasource = server.datasource;
        replaceLive(context, datasource, defaultDatabase());

        datasource.addOrUpdateMappingRecord(TABLE, "zzq", "測試", 7);
        datasource.setImConfig(TABLE, LIME.IM_FULL_NAME, "我的輸入法");
        try (SQLiteDatabase db = openLive()) {
            db.execSQL("insert into related (pword, cword, score, basescore) values ('萊', '姆', 9, 0)");
            // A pair that the user added in the editor and never picked.
            db.execSQL("insert into related (pword, cword, score, basescore) values ('萊', '加', 0, 0)");
        }
        SearchServer.resetCache(true);

        view = new RecordingView();
        controller = new SetupImController(context, server, new SearchServer(context));
        controller.setSettingsView(view);

        dir = new File(context.getCacheDir(), "data-safety-" + SystemClock.elapsedRealtimeNanos());
        assertTrue(dir.mkdirs());
        assertUserDataComplete();
    }

    @After
    public void tearDown() {
        File[] files = dir.listFiles();
        if (files != null) for (File file : files) assertTrue(file.delete());
        assertTrue(dir.delete());
    }

    // ---------------------------------------------------------------- restore: faults 1, 2 and 4

    @Test
    public void restoreOfGoodBackupBringsTheDataBack() throws Exception {
        File backup = new File(dir, "backup.zip");
        controller.performBackup(Uri.fromFile(backup));
        datasource.clearTable(TABLE);
        datasource.clearTable(RELATED);

        controller.performRestore(Uri.fromFile(backup));

        assertUserDataComplete();
        assertNoError();
    }

    @Test
    public void fault1_restoreThatBreaksHalfWayKeepsTheOldData() throws Exception {
        // The read fails on the checksum when the entry has already been written: the same moment
        // as a full disk or a process that is killed half way.
        File backup = zip("damaged.zip", "databases/lime.db", defaultDatabase());
        flipByteInFirstEntry(backup, "databases/lime.db", 200_000);

        assertRestoreRefused(backup);
    }

    @Test
    public void fault1_restoreOfCutOffZipKeepsTheOldData() throws Exception {
        byte[] whole = readFile(zip("whole.zip", "databases/lime.db", defaultDatabase()));
        assertRestoreRefused(file("cut.zip", Arrays.copyOf(whole, whole.length / 2)));
    }

    /** Not the text about the storage space: the user must know that this file is of no use. */
    @Test
    public void restoreOfDamagedZipSaysThatTheFileIsDamaged() throws Exception {
        File checksum = zip("checksum.zip", "databases/lime.db", defaultDatabase());
        flipByteInFirstEntry(checksum, "databases/lime.db", 200_000);
        File backup = new File(dir, "backup.zip");
        controller.performBackup(Uri.fromFile(backup));
        byte[] packed = readFile(backup);
        System.arraycopy(noise(50_000), 0, packed, packed.length / 2, 50_000);
        byte[] half = Arrays.copyOf(readFile(backup), packed.length / 2);

        for (File damaged : new File[]{checksum, file("packed.zip", packed), file("half.zip", half), file("no.zip", noise(20_000))}) {
            assertRestoreRefused(damaged);
            assertTrue(damaged.getName() + ": " + view.errors, view.errors.contains(context.getString(R.string.error_restore_file)));
        }
    }

    @Test
    public void fault2_restoreOfZipWithoutDatabaseKeepsTheOldData() throws Exception {
        assertRestoreRefused(zip("other.zip", "readme.txt", text("hello")));
        assertRestoreRefused(zip("similar-name.zip", "databases/notlime.db", defaultDatabase()));
    }

    @Test
    public void fault2_restoreOfDatabaseOfAnotherAppKeepsTheOldData() throws Exception {
        File foreign = database("foreign.db", 1, "create table notes (_id integer primary key, body text)",
                "insert into notes (body) values (hex(randomblob(20000)))");
        assertTrue("must be over the size at which LIME copies the default db", foreign.length() > 10_000);
        assertRestoreRefused(zip("foreign.zip", "databases/lime.db", readFile(foreign)));
    }

    @Test
    public void fault2_restoreOfVerySmallDatabaseKeepsTheOldData() throws Exception {
        assertRestoreRefused(zip("empty.zip", "databases/lime.db", new byte[0]));
        File small = database("small.db", 105, "pragma page_size = 512", "vacuum");
        assertTrue(small.length() < 10_000);
        assertRestoreRefused(zip("small.zip", "databases/lime.db", readFile(small)));
    }

    @Test
    public void fault2_restoreOfFileThatIsNoDatabaseKeepsTheOldData() throws Exception {
        assertRestoreRefused(zip("text.zip", "databases/lime.db", noise(20_000)));
    }

    @Test
    public void fault2_restoreOfDamagedDatabaseKeepsTheOldData() throws Exception {
        byte[] bytes = defaultDatabase();
        // Keep the header and schema, destroy pages in the middle.
        System.arraycopy(noise(400_000), 0, bytes, 400_000, 400_000);
        assertRestoreRefused(zip("pages.zip", "databases/lime.db", bytes));
    }

    @Test
    public void fault4_restoreOfNewerDatabaseVersionIsRefused() throws Exception {
        File newer = file("newer.db", defaultDatabase());
        try (SQLiteDatabase db = SQLiteDatabase.openDatabase(newer.getPath(), null, SQLiteDatabase.OPEN_READWRITE)) {
            db.setVersion(106);
        }
        assertRestoreRefused(zip("newer.zip", "databases/lime.db", readFile(newer)));
    }

    /** If lime.db is deleted before the new file is in place, a stop in between loses everything. */
    @Test
    @SuppressWarnings("deprecation") // The new constructor needs API 29.
    public void fault3_newDatabaseComesInOneStep() throws Exception {
        File backup = new File(dir, "backup.zip");
        controller.performBackup(Uri.fromFile(backup));
        List<Integer> events = Collections.synchronizedList(new ArrayList<>());
        FileObserver observer = new FileObserver(liveFile().getParent()) {
            @Override public void onEvent(int event, String path) {
                if ("lime.db".equals(path)) events.add(event & FileObserver.ALL_EVENTS);
            }
        };
        observer.startWatching();
        try {
            controller.performRestore(Uri.fromFile(backup));
            long end = SystemClock.elapsedRealtime() + 5_000;
            while (!events.contains(FileObserver.MOVED_TO) && SystemClock.elapsedRealtime() < end) SystemClock.sleep(50);
        } finally {
            observer.stopWatching();
        }
        assertTrue("the new file is moved in: " + events, events.contains(FileObserver.MOVED_TO));
        for (int gone : new int[]{FileObserver.DELETE, FileObserver.MOVED_FROM, FileObserver.CREATE}) {
            assertFalse("the place must never be empty: " + events, events.contains(gone));
        }
        assertUserDataComplete();
    }

    @Test
    public void failedResetToTheDefaultKeepsTheOldDataAndIsNoSuccess() throws Exception {
        // A folder that is not empty is in the way of the new file.
        File inTheWay = new File(liveFile().getPath() + ".default_tmp");
        File content = new File(inTheWay, "x");
        assertTrue(inTheWay.mkdir() && content.createNewFile());
        try {
            assertFalse(controller.restoredToDefault());
            settle();
            assertUserDataComplete();
            assertFalse("the user must see an error", view.errors.isEmpty());
            assertEquals("no success message", Collections.emptyList(), view.messages);
        } finally {
            assertTrue(content.delete());
            inTheWay.delete();
        }
        assertTrue(controller.restoredToDefault());
        assertEquals(Collections.emptyList(), words());
    }

    /** The database of LIME until 6.1.38 has cj5, ecj and wb without an index, so an old backup has none either. */
    @Test
    public void restoreOfAnOldBackupCreatesTheMissingCodeIndexes() throws Exception {
        assertEquals(Collections.emptyList(), codeIndexes());

        controller.performRestore(Uri.fromFile(zip("old.zip", "databases/lime.db", defaultDatabase())));

        assertNoError();
        assertEquals(Arrays.asList("cj5_idx_code", "ecj_idx_code", "wb_idx_code"), codeIndexes());
    }

    private List<String> codeIndexes() {
        List<String> names = new ArrayList<>();
        try (SQLiteDatabase db = openLive(); android.database.Cursor cursor = db.rawQuery("select name from sqlite_master"
                + " where type = 'index' and tbl_name in ('cj5', 'ecj', 'wb') order by name", null)) {
            while (cursor.moveToNext()) names.add(cursor.getString(0));
        }
        return names;
    }

    /** LIME gave names with a slash at the start from 2015 to 2025, and iOS gives names without a folder. */
    @Test
    public void restoreAcceptsTheNamesOfAllVersionsOfLime() throws Exception {
        File copy = new File(dir, "names.zip");
        controller.performBackup(Uri.fromFile(copy));
        byte[] database = databaseIn(copy);
        for (String name : new String[]{"/databases/lime.db", "lime.db"}) {
            datasource.clearTable(TABLE);
            controller.performRestore(Uri.fromFile(zip("old-name.zip", name, database)));
            assertUserDataComplete();
        }
    }

    /** Unpacked on a computer, perhaps by the browser, and packed again: the folder comes first in all names. */
    @Test
    public void restoreAcceptsABackupThatWasPackedAgain() throws Exception {
        File copy = new File(dir, "whole.zip");
        controller.performBackup(Uri.fromFile(copy));
        byte[] database = databaseIn(copy);
        byte[] manifest = text("{\"schema\":1,\"sourcePlatform\":\"ios\",\"preferences\":{\"cj_im_reverselookup\":\"dayi\"}}");
        SharedPreferences prefs = PreferenceManager.getDefaultSharedPreferences(context);
        Map<String, ?> before = prefs.getAll();
        try {
            for (String[] names : new String[][]{
                    {"LimeBackup/lime.db", "LimeBackup/preferences/lime_prefs.json"},
                    {"備份/2026/databases/lime.db", "備份/2026/preferences/lime_prefs.json"},
                    {"LimeBackup\\databases\\lime.db", "LimeBackup\\preferences\\lime_prefs.json"}}) {
                datasource.clearTable(TABLE);
                assertTrue(prefs.edit().remove("cj_im_reverselookup").commit());
                File backup = new File(dir, "again.zip");
                try (ZipOutputStream out = new ZipOutputStream(new FileOutputStream(backup))) {
                    // The Mac adds the files that start with "._".
                    addEntry(out, "__MACOSX/LimeBackup/._lime.db", text("no database"));
                    addEntry(out, names[0], database);
                    addEntry(out, "__MACOSX/LimeBackup/preferences/._lime_prefs.json", text("no settings"));
                    addEntry(out, names[1], manifest);
                }
                controller.performRestore(Uri.fromFile(backup));
                assertUserDataComplete();
                assertEquals(names[1], "dayi", prefs.getString("cj_im_reverselookup", null));
            }
        } finally {
            putBack(prefs, before);
        }
    }

    /** LIME must not guess which of them the user wants. Before, it took the last one without a word. */
    @Test
    public void restoreRefusesTwoDatabasesInOneFile() throws Exception {
        File copy = new File(dir, "whole.zip");
        controller.performBackup(Uri.fromFile(copy));
        byte[] database = databaseIn(copy);
        datasource.addOrUpdateMappingRecord(TABLE, "later", "後來", 1);
        List<String> present = words();
        for (String[] names : new String[][]{{"lime.db", "old/lime.db"}, {"databases/lime.db", "lime.db"},
                {"2025/lime.db", "2026/databases/lime.db"}}) {
            File backup = new File(dir, "two.zip");
            try (ZipOutputStream out = new ZipOutputStream(new FileOutputStream(backup))) {
                for (String name : names) addEntry(out, name, database);
            }
            view.clear();
            assertThrows(Exception.class, () -> controller.performRestore(Uri.fromFile(backup)));
            settle();
            assertEquals(present, words());
            assertTrue(view.errors.toString(), view.errors.toString().contains(context.getString(R.string.error_restore_several)));
            assertNoSuccessMessage();
        }
    }

    private static byte[] databaseIn(File backup) throws IOException {
        try (ZipFile zip = new ZipFile(backup); InputStream input = zip.getInputStream(zip.getEntry("databases/lime.db"))) {
            return readAll(input);
        }
    }

    // ---------------------------------------------------------------- a backup over an older file

    /** The end of a longer old file must not stay behind the new backup: a ZIP is read from its end. */
    @Test
    @SdkSuppress(minSdkVersion = 29)
    public void backup_overAnOlderLargerFileCanBeRestored() throws Exception {
        for (Storage storage : new Storage[]{Storage.USUAL, Storage.REFUSES_WT, Storage.IGNORES_T}) {
            File document = file("document.zip", olderLargerBackup());
            long before = document.length();
            backUpInto(document, storage);
            assertTrue(storage + ": " + document.length(), document.length() < before);

            datasource.clearTable(TABLE);
            controller.performRestore(Uri.fromFile(document));
            assertUserDataComplete();
            assertNoError();
        }
    }

    /** Nothing says if the old content goes away, so the old backup must stay as it is. */
    @Test
    @SdkSuppress(minSdkVersion = 29)
    public void backup_thatCouldDamageTheOldFileIsRefused() throws Exception {
        byte[] older = olderLargerBackup();
        File document = file("document.zip", older);
        assertBackupFailed(document, Storage.REFUSES_WT_AND_HAS_NO_SIZE);
        assertArrayEquals(older, readFile(document));
    }

    /** An incomplete or empty file would look like a good backup until the user needs it. */
    @Test
    @SdkSuppress(minSdkVersion = 29)
    public void backup_thatFailsNeverSaysThatItIsComplete() throws Exception {
        allowNotifications();
        backUpInto(file("good.zip", new byte[0]), Storage.USUAL);
        waitForNotification(R.string.l3_initial_backup_end);

        for (byte[] old : new byte[][]{new byte[0], olderLargerBackup()}) {
            File document = file("document.zip", old);
            assertBackupFailed(document, Storage.BREAKS_WHILE_WRITING);
            assertFalse("the incomplete file is still there", document.exists());
            waitForNotification(R.string.l3_initial_backup_error);
        }
        File document = file("document.zip", new byte[0]);
        assertBackupFailed(document, Storage.CANNOT_BE_OPENED);
        assertFalse("the empty file is still there", document.exists());
    }

    private byte[] olderLargerBackup() throws IOException {
        // Stored without compression, so it is much larger than a backup of LIME.
        return readFile(zip("older.zip", "databases/lime.db", defaultDatabase()));
    }

    private void assertBackupFailed(File document, Storage storage) {
        view.clear();
        Exception error = assertThrows(Exception.class, () -> backUpInto(document, storage));
        assertEquals(context.getString(R.string.error_backup_not_written), error.getMessage());
        settle();
        assertFalse("the user must see an error", view.errors.isEmpty());
        assertUserDataComplete();
    }

    private void backUpInto(File document, Storage storage) throws Exception {
        java.lang.reflect.Field field = DBServer.class.getDeclaredField("appContext");
        field.setAccessible(true);
        Context old = (Context) field.get(server);
        ContentResolver resolver = ContentResolver.wrap(new OneDocument(document, storage));
        field.set(server, new ContextWrapper(old) {
            @Override public ContentResolver getContentResolver() { return resolver; }
        });
        try {
            controller.performBackup(Uri.parse("content://org.limeime.test.documents/document/1"));
        } finally {
            field.set(server, old);
        }
    }

    private void allowNotifications() {
        if (Build.VERSION.SDK_INT >= 33) {
            InstrumentationRegistry.getInstrumentation().getUiAutomation()
                    .grantRuntimePermission(context.getPackageName(), "android.permission.POST_NOTIFICATIONS");
        }
    }

    /** All messages of LIME use one notification, so the newest one is the one that the user sees. */
    private void waitForNotification(int message) {
        String text = context.getString(message), found = null;
        for (int i = 0; i < 50 && !text.equals(found); i++) {
            SystemClock.sleep(100);
            for (StatusBarNotification shown : context.getSystemService(NotificationManager.class).getActiveNotifications()) {
                found = String.valueOf(shown.getNotification().extras.getCharSequence("android.text"));
            }
        }
        assertEquals(text, found);
    }

    /** What the app that stores the file does with "wt" and "w". */
    private enum Storage { USUAL, REFUSES_WT, IGNORES_T, REFUSES_WT_AND_HAS_NO_SIZE, BREAKS_WHILE_WRITING, CANNOT_BE_OPENED }

    private static class OneDocument extends ContentProvider {
        private final File file;
        private final Storage storage;

        OneDocument(File file, Storage storage) {
            this.file = file;
            this.storage = storage;
        }

        @Override public ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
            int flags = ParcelFileDescriptor.parseMode(mode);
            if (mode.startsWith("w")) {
                switch (storage) {
                    case REFUSES_WT:
                    case REFUSES_WT_AND_HAS_NO_SIZE:
                        if (mode.contains("t")) throw new IllegalArgumentException("mode " + mode);
                        flags = ParcelFileDescriptor.MODE_WRITE_ONLY;
                        break;
                    case IGNORES_T:
                        flags = ParcelFileDescriptor.MODE_WRITE_ONLY;
                        break;
                    case CANNOT_BE_OPENED:
                        throw new FileNotFoundException("no network");
                    default:
                }
                if (storage == Storage.REFUSES_WT_AND_HAS_NO_SIZE || storage == Storage.BREAKS_WHILE_WRITING) {
                    try {
                        ParcelFileDescriptor[] pipe = ParcelFileDescriptor.createPipe();
                        if (storage == Storage.BREAKS_WHILE_WRITING) pipe[0].close(); // Each write fails.
                        else new Thread(() -> writeOverTheStart(pipe[0])).start();
                        return pipe[1];
                    } catch (IOException e) {
                        throw new FileNotFoundException(e.toString());
                    }
                }
            } else if (storage == Storage.REFUSES_WT_AND_HAS_NO_SIZE) {
                throw new FileNotFoundException("only for writing");
            }
            return ParcelFileDescriptor.open(file, flags);
        }

        /** As an app that sends the content on: the end of a longer old file stays. */
        private void writeOverTheStart(ParcelFileDescriptor content) {
            try (InputStream input = new ParcelFileDescriptor.AutoCloseInputStream(content);
                 RandomAccessFile output = new RandomAccessFile(file, "rw")) {
                byte[] buffer = new byte[8192];
                int count;
                while ((count = input.read(buffer)) != -1) output.write(buffer, 0, count);
            } catch (IOException e) {
                throw new AssertionError(e);
            }
        }

        @Override public Bundle call(String method, String argument, Bundle extras) {
            assertEquals("android:deleteDocument", method);
            assertTrue(file.delete());
            return Bundle.EMPTY;
        }
        @Override public boolean onCreate() { return true; }
        @Override public String getType(Uri uri) { return null; }
        @Override public Uri insert(Uri uri, ContentValues values) { return null; }
        @Override public int delete(Uri uri, String where, String[] arguments) { return 0; }
        @Override public int update(Uri uri, ContentValues values, String where, String[] arguments) { return 0; }
        @Override public Cursor query(Uri uri, String[] columns, String where, String[] arguments, String order) { return null; }
    }

    // ---------------------------------------------------------------- files that cannot be read

    @Test
    public void unreadableFile_importShowsAnError() throws Exception {
        assertNull(controller.copyForImport(Uri.fromFile(new File(dir, "gone.limedb")), "gone.limedb"));
        settle();
        assertEquals(Collections.singletonList(context.getString(R.string.error_file_copy)), view.errors);
        assertUserDataComplete();
    }

    @Test
    public void unreadableFile_noPartOfTheFileStays() throws Exception {
        // This file opens, but reading it fails.
        assertNull(controller.copyForImport(Uri.parse("file:///proc/self/mem"), "half.limedb"));
        assertFalse(new File(context.getCacheDir(), "imports/half.limedb").exists());
        settle();
        assertFalse("the user must see an error", view.errors.isEmpty());
    }

    @Test
    public void unreadableFile_restoreShowsAnError() throws Exception {
        assertRestoreRefused(new File(dir, "gone.zip"));
        assertTrue(view.errors.contains(context.getString(R.string.error_file_copy)));
    }

    // ---------------------------------------------------------------- temporary copies

    @Test
    public void temporaryCopies_areGoneAfterAnImport() throws Exception {
        byte[] good = readFile(zip("good.limedb", "custom.db", goodMappingDatabase()));
        byte[] bad = readFile(zip("bad.limedb", "custom.db", noise(20_000)));
        for (byte[] content : new byte[][]{good, bad}) {
            File copy = controller.copyForImport(Uri.fromFile(file("chosen", content)), "table.limedb");
            controller.importZippedDb(copy, TABLE, true);
            assertNoTemporaryCopies();
        }
        for (String content : new String[]{"%chardef begin\nabc 新\n%chardef end\n", "%chardef begin\n"}) {
            File copy = controller.copyForImport(Uri.fromFile(file("chosen", text(content))), "table.cin");
            importText(copy);
            assertNoTemporaryCopies();
        }
        controller.importDbDefaultRelated();
        assertNoTemporaryCopies();

        File source = zip("mine.limedb", "custom.db", goodMappingDatabase());
        controller.importZippedDb(source, TABLE, true);
        assertTrue("only the own copy is deleted", source.exists());
    }

    @Test
    public void temporaryCopies_ofAStoppedLimeAreDeletedAtTheNextStart() throws Exception {
        File data = ContextCompat.getDataDir(context);
        File cache = context.getCacheDir();
        String[] databaseCopies = {".restore_tmp", ".restore_tmp-journal", ".default_tmp"};
        List<File> left = new ArrayList<>();
        for (String suffix : databaseCopies) left.add(new File(liveFile().getPath() + suffix));
        left.add(new File(data, "shared_prefs.bak"));
        left.add(new File(data, "preferences/lime_prefs.json"));
        for (String name : new String[]{"backup.zip", "lime.db", "limehd/custom.db", "imports/array.cin",
                "temp123zip", "default-45.db"}) {
            left.add(new File(cache, name));
        }
        List<File> others = Arrays.asList(new File(cache, "default.db"), new File(cache, "temp.zip"),
                new File(liveFile().getPath() + ".mine"));
        try {
            for (List<File> files : Arrays.asList(left, others)) {
                for (File file : files) {
                    file.getParentFile().mkdirs();
                    write(file, text("x"));
                }
            }

            DBServer.deleteOldTemporaryFiles(context);

            for (File file : left) assertFalse(file.getPath(), file.exists());
            for (File file : others) assertTrue(file.getPath(), file.exists());
            assertUserDataComplete();
        } finally {
            for (File file : others) file.delete();
        }
    }

    private void assertNoTemporaryCopies() {
        File cache = context.getCacheDir();
        for (String folder : new String[]{"limehd", "imports"}) {
            String[] names = new File(cache, folder).list();
            assertEquals(folder, Collections.emptyList(), names == null ? Collections.emptyList() : Arrays.asList(names));
        }
        String[] names = cache.list();
        assertNotNull(names);
        for (String name : names) assertFalse(name, name.equals("lime.db") || name.matches("default-?\\d+\\.db.*"));
    }

    // ---------------------------------------------------------------- import: faults 5 and 6

    @Test
    public void importOfGoodTableReplacesTheTable() throws Exception {
        controller.importZippedDb(zip("good.limedb", "custom.db", goodMappingDatabase()), TABLE, false);

        assertEquals(Collections.singletonList("abc|新|0"),
                rows("select code || '|' || word || '|' || score from custom"));
        assertEquals(Collections.singletonList("新表"),
                rows("select desc from im where code='custom' and title='name'"));
        assertRelatedOfUserComplete();
        assertNoError();
    }

    @Test
    public void importOfGoodTableKeepsTheLearnedWords() throws Exception {
        controller.importZippedDb(zip("good.limedb", "custom.db", goodMappingDatabase()), TABLE, true);

        assertEquals(Arrays.asList("abc|新", "zzq|測試"),
                rows("select code || '|' || word from custom order by code"));
        assertNoError();
    }

    @Test
    public void learned_importWithoutThemPutsNothingBack() throws Exception {
        importText(goodText());

        assertEquals(Arrays.asList("abc|新|0", "abd|舊|0"), words());
        assertNoError();
    }

    @Test
    public void learned_importThatCannotPutThemBackIsRefused() throws Exception {
        // Only a word that comes back has this code, so the import itself works.
        try (SQLiteDatabase db = openLive()) {
            db.execSQL("create trigger broken before insert on custom when new.code='zzq'"
                    + " begin select raise(abort, 'test'); end");
        }

        view.clear();
        controller.importZippedDb(zip("good.limedb", "custom.db", goodMappingDatabase()), TABLE, true);
        assertRefused("table");

        importText(goodText(), true);
        assertRefused("text");
    }

    @Test
    public void learned_savedWordsStayUntilTheyAreBack() throws Exception {
        controller.clearTable(TABLE, true);
        // Without the learned words. They stay saved.
        controller.importZippedDb(zip("good.limedb", "custom.db", goodMappingDatabase()), TABLE, false);
        datasource.addOrUpdateMappingRecord(TABLE, "abc", "新", 4);
        controller.clearTable(TABLE, true);
        // Nothing learned in the table now.
        controller.clearTable(TABLE, true);

        importText(goodText(), true);

        assertEquals(Arrays.asList("abc|新|4", "abd|舊|0", "zzq|測試|7"), words());
        assertEquals("the copy goes after the words are back", Collections.emptyList(),
                rows("select name from sqlite_master where name like 'custom_user%'"));
        assertNoError();
    }

    @Test
    public void learned_removedTableComesBackWithTheLearnedWords() throws Exception {
        assertTrue(new ManageImController(new SearchServer(context)).removeTable(TABLE, true));
        assertEquals(Collections.emptyList(), words());

        controller.importZippedDb(zip("good.limedb", "custom.db", goodMappingDatabase()), TABLE, true);

        assertEquals(Arrays.asList("abc|新|0", "zzq|測試|7"), words());
    }

    @Test
    public void learned_higherScoreWinsBetweenTwoSavedCopies() throws Exception {
        controller.clearTable(TABLE, true);
        datasource.addOrUpdateMappingRecord(TABLE, "zzq", "測試", 2);
        controller.importZippedDb(zip("good.limedb", "custom.db", goodMappingDatabase()), TABLE, true);

        assertEquals(Arrays.asList("abc|新|0", "zzq|測試|7"), words());
    }

    @Test
    public void learned_phoneticWordComesBackWithItsCodeWithoutTones() throws Exception {
        datasource.addOrUpdateMappingRecord("phonetic", "zzq3", "測試", 7);
        byte[] table = readQuietly(database("phonetic.db", 105, "create table custom " + MAPPING_COLUMNS,
                "create table im " + IM_COLUMNS,
                "insert into custom (code, code3r, word, score, basescore) values ('su3', 'su', '你', 0, 1)"));
        controller.importZippedDb(zip("phonetic.limedb", "phonetic.db", table), "phonetic", true);

        assertEquals(Arrays.asList("su|你|0", "zzq|測試|7"),
                rows("select code3r || '|' || word || '|' || score from phonetic order by code"));
    }

    /** Every released table of 注音 names the layout of 標準. The keyboard then showed 標準, and LIME read 許氏 or 倚天. */
    @Test
    public void phonetic_importedTableGetsTheLayoutOfTheChosenType() throws Exception {
        String[][] cases = {{null, "phonetic"}, {"phonetic", "phonetic"}, {"standard", "phonetic"},
                {"eten", "phoneticet41"}, {"eten26", "limenum"}, {"eten26_symbol", "et26"},
                {"hsu", "limenum"}, {"hsu_symbol", "hsu"}};
        withPhoneticType(prefs -> {
            for (String[] test : cases) {
                for (String named : new String[]{"phonetic", null}) {
                    for (boolean keepLearned : new boolean[]{false, true}) {
                        prefs.edit().putString("phonetic_keyboard_type", test[0]).commit();
                        String name = test[0] + ", file with " + named + ", keep learned words: " + keepLearned;
                        importPhonetic(named, keepLearned);
                        assertEquals(name, Collections.singletonList(test[1]), phoneticLayouts());

                        assertTrue(new ManageImController(new SearchServer(context)).removeTable("phonetic", keepLearned));
                        assertEquals(name, Collections.emptyList(), phoneticLayouts());
                        importPhonetic(named, keepLearned);
                        assertEquals(name + ", installed again", Collections.singletonList(test[1]), phoneticLayouts());
                        assertEquals(name, test[0], prefs.getString("phonetic_keyboard_type", null));
                    }
                }
            }
        });
    }

    /** A table can name another layout on purpose. It stays, and LIME reads the keys as they show. */
    @Test
    public void phonetic_layoutThatATableNamesOnPurposeStays() throws Exception {
        String[][] cases = {{"standard", "hsu", "hsu_symbol"}, {null, "hsu", "hsu_symbol"}, {"hsu", "hsu", "hsu"},
                {"hsu", "phoneticet41", "eten"}, {"eten", "et26", "eten26_symbol"},
                {"hsu_symbol", "lime", "hsu_symbol"}, {"standard", "limenum", "standard"}};
        withPhoneticType(prefs -> {
            for (String[] test : cases) {
                prefs.edit().putString("phonetic_keyboard_type", test[0]).commit();
                importPhonetic(test[1], false);
                assertEquals(test[0], Collections.singletonList(test[1]), phoneticLayouts());
                assertEquals(test[0] + " with " + test[1], test[2], prefs.getString("phonetic_keyboard_type", null));
            }
        });
    }

    /** LIME 6.1.38 on the iPhone saved the picked type with an older layout, mostly the one of 標準. */
    @Test
    public void phonetic_restoredIphoneBackupGetsTheLayoutOfItsType() throws Exception {
        String[][] cases = {{"et_41", "phonetic", "phoneticet41", "eten"}, {"hsu", "phonetic", "limenum", "hsu"},
                {"hsu_symbol", "phonetic", "hsu", "hsu_symbol"}, {"eten26", "phonetic", "limenum", "eten26"},
                {"eten26_symbol", "phonetic", "et26", "eten26_symbol"}, {"standard", "phonetic", "phonetic", "standard"},
                {"hsu", "lime", "lime", "hsu"}, {"et_41", "phoneticet41", "phoneticet41", "eten"}};
        withPhoneticType(prefs -> {
            for (String[] test : cases) {
                String name = test[0] + " with " + test[1];
                byte[] manifest = text("{\"schema\":1,\"sourcePlatform\":\"ios\",\"preferences\":{\"phonetic_keyboard_type\":\""
                        + test[0] + "\"}}");
                File own = backupWithLayout(test[1]);
                File backup = new File(dir, "iphone.zip");
                try (ZipOutputStream out = new ZipOutputStream(new FileOutputStream(backup))) {
                    addEntry(out, "lime.db", databaseIn(own));
                    addEntry(out, "preferences/lime_prefs.json", manifest);
                }
                prefs.edit().putString("phonetic_keyboard_type", "standard").commit();
                controller.performRestore(Uri.fromFile(backup));
                assertEquals(name, Collections.singletonList(test[2]), phoneticLayouts());
                assertEquals(name, test[3], prefs.getString("phonetic_keyboard_type", null));
            }
        });
    }

    /** LIME 6.1.38 restored an iPhone backup, and then the user made a backup on this phone. The keys were read as 標準. */
    @Test
    public void phonetic_nameOfAnIphoneInAnAndroidBackupKeepsTheReading() throws Exception {
        String[][] cases = {{"et_41", "phonetic", "standard"}, {"et_41", "phoneticet41", "eten"}, {"hsu", "phonetic", "hsu"}};
        withPhoneticType(prefs -> {
            for (String[] test : cases) {
                for (boolean manifest : new boolean[]{true, false}) {
                    String name = test[0] + " with " + test[1] + ", manifest: " + manifest;
                    prefs.edit().putString("phonetic_keyboard_type", test[0]).commit();
                    File backup = backupWithLayout(test[1]);
                    if (!manifest) backup = withoutManifest(backup);
                    prefs.edit().putString("phonetic_keyboard_type", "standard").commit();
                    controller.performRestore(Uri.fromFile(backup));
                    assertEquals(name, Collections.singletonList(test[1]), phoneticLayouts());
                    assertEquals(name, test[2], prefs.getString("phonetic_keyboard_type", null));
                }
            }
        });
    }

    private File backupWithLayout(String layout) throws Exception {
        datasource.setIMConfigKeyboard("phonetic", layout, layout);
        File backup = new File(dir, "layout" + SystemClock.elapsedRealtimeNanos() + ".zip");
        controller.performBackup(Uri.fromFile(backup));
        assertEquals(Collections.singletonList(layout), phoneticLayouts());
        return backup;
    }

    private File withoutManifest(File backup) throws IOException {
        File copy = new File(dir, "old" + SystemClock.elapsedRealtimeNanos() + ".zip");
        try (ZipFile in = new ZipFile(backup); ZipOutputStream out = new ZipOutputStream(new FileOutputStream(copy))) {
            for (ZipEntry entry : Collections.list(in.entries())) {
                if (entry.isDirectory() || entry.getName().endsWith("lime_prefs.json")) continue;
                try (InputStream input = in.getInputStream(entry)) {
                    addEntry(out, entry.getName(), readAll(input));
                }
            }
        }
        return copy;
    }

    private interface PhoneticBody {
        void run(SharedPreferences prefs) throws Exception;
    }

    private void withPhoneticType(PhoneticBody body) throws Exception {
        SharedPreferences prefs = PreferenceManager.getDefaultSharedPreferences(context);
        String type = prefs.getString("phonetic_keyboard_type", null);
        try {
            body.run(prefs);
        } finally {
            prefs.edit().putString("phonetic_keyboard_type", type).commit();
        }
    }

    private void importPhonetic(String layout, boolean keepLearned) throws IOException {
        String name = "phonetic" + SystemClock.elapsedRealtimeNanos();
        List<String> sql = new ArrayList<>(Arrays.asList("create table custom " + MAPPING_COLUMNS,
                "create table im " + IM_COLUMNS,
                "insert into custom (code, code3r, word, score, basescore) values ('su3', 'su', '你', 0, 1)",
                "insert into im (code, title, desc) values ('phonetic', 'name', '注音輸入法')"));
        if (layout != null) {
            sql.add("insert into im (code, title, desc, keyboard) values ('phonetic', 'keyboard', 'x', '" + layout + "')");
        }
        byte[] table = readQuietly(database(name + ".db", 105, sql.toArray(new String[0])));
        controller.importZippedDb(zip(name + ".limedb", "phonetic.db", table), "phonetic", keepLearned);
        assertEquals("the table is there", Collections.singletonList("你"), rows("select word from phonetic"));
    }

    private List<String> phoneticLayouts() {
        return rows("select keyboard from im where code = 'phonetic' and title = 'keyboard'");
    }

    private void assertRefused(String name) {
        settle();
        assertUserDataComplete();
        assertFalse(name + ": the user must see an error", view.errors.isEmpty());
        assertNoSuccessMessage();
    }

    private List<String> words() {
        return rows("select code || '|' || word || '|' || score from custom order by code, _id");
    }

    private File goodText() throws IOException {
        return file("good.cin", text("%gen_inp\n%ename good\n%cname 好\n%chardef begin\nabc 新\nabd 舊\n%chardef end\n"));
    }

    @Test
    public void fault5_importWithoutTheTableKeepsTheOldTable() throws Exception {
        File foreign = database("foreign.db", 1, "create table notes (_id integer primary key, body text)");
        assertImportRefused(zip("foreign.limedb", "custom.db", readFile(foreign)), TABLE);
    }

    /** Such a table loses a few words without any error. Only the check of the whole file sees it. */
    @Test
    public void fault5_importOfDamagedTableThatStillHasWordsKeepsTheOldTable() throws Exception {
        byte[] bytes = readFile(database("cells.db", 105, "create table custom " + MAPPING_COLUMNS,
                "with recursive n(i) as (select 1 union all select i + 1 from n where i < 3000)"
                        + " insert into custom (code, word) select 'a' || i, '字' || i from n"));
        int pageSize = number(bytes, 16);
        int page = 0;
        for (int offset = pageSize; offset < bytes.length; offset += pageSize) {
            if (bytes[offset] == 13 && number(bytes, offset + 3) > 50) page = offset;
        }
        assertTrue(page > 0);
        int fewer = number(bytes, page + 3) - 5;
        bytes[page + 3] = (byte) (fewer >> 8);
        bytes[page + 4] = (byte) fewer;
        File damaged = file("read.db", bytes);
        assertEquals("the words can still be read", Collections.singletonList("2995"),
                rows(damaged, "select count(*) from custom"));

        assertImportRefused(zip("cells.limedb", "custom.db", bytes), TABLE);
    }

    private static int number(byte[] bytes, int offset) {
        return (bytes[offset] & 0xff) << 8 | bytes[offset + 1] & 0xff;
    }

    @Test
    public void fault5_importOfEmptyTableKeepsTheOldTable() throws Exception {
        File empty = database("empty.db", 105, "create table custom " + MAPPING_COLUMNS,
                "create table im " + IM_COLUMNS);
        assertImportRefused(zip("empty.limedb", "custom.db", readFile(empty)), TABLE);
    }

    @Test
    public void fault5_importOfZipWithWrongChecksumKeepsTheOldTable() throws Exception {
        File damaged = zip("damaged.limedb", "custom.db", goodMappingDatabase());
        flipByteInFirstEntry(damaged, "custom.db", 5_000);
        assertImportRefused(damaged, TABLE);
    }

    /** The worst case: Android's default handler can delete all of lime.db after a failed ATTACH. */
    @Test
    public void fault5b_importOfFileThatIsNoDatabaseKeepsAllOfTheOldData() throws Exception {
        assertOtherTablesSurvive(zip("noise.limedb", "custom.db", noise(20_000)), TABLE);
    }

    @Test
    public void fault5b_importOfRelatedThatIsNoDatabaseKeepsAllOfTheOldData() throws Exception {
        assertOtherTablesSurvive(zip("noise.limedb", "related.db", noise(20_000)), RELATED);
    }

    /** The checksum is right and the header is intact, but the rest of the file is missing. */
    @Test
    public void fault5b_importOfCutOffDatabaseKeepsAllOfTheOldData() throws Exception {
        byte[] cut = Arrays.copyOf(defaultDatabase(), 100_000);
        assertOtherTablesSurvive(zip("cut.limedb", "custom.db", cut), TABLE);
    }

    @Test
    public void fault5_importOfRelatedWithoutTheTableKeepsTheOldPairs() throws Exception {
        assertImportRefused(zip("table.limedb", "custom.db", goodMappingDatabase()), RELATED);
    }

    @Test
    public void fault5_importOfTextWithoutWordsKeepsTheOldTable() throws Exception {
        assertTextImportRefused(file("empty.cin", new byte[0]));
        assertTextImportRefused(file("noise.cin", new byte[4_000]));
    }

    @Test
    public void fault5_importOfMissingTextKeepsTheOldTable() throws Exception {
        assertTextImportRefused(new File(dir, "gone.cin"));
    }

    // A text of another encoding: a reader puts U+FFFD for wrong bytes and goes on.

    private static final String CIN = "%cname 好\n%chardef begin\nabc 木\nabd 舊\n%chardef end\n";
    /** In UTF-16, 木 has the bytes of two ASCII characters. */
    private static final String LIME_TEXT = "abc|木\nabd|舊\n";

    @Test
    public void encoding_utf16WithBomKeepsTheOldTable() throws Exception {
        for (String text : new String[]{LIME_TEXT, CIN}) {
            assertNotUtf8(text, ("\uFEFF" + text).getBytes(StandardCharsets.UTF_16LE), 1);
            assertNotUtf8(text, ("\uFEFF" + text).getBytes(StandardCharsets.UTF_16BE), 1);
        }
    }

    @Test
    public void encoding_utf16WithoutBomKeepsTheOldTable() throws Exception {
        for (String text : new String[]{LIME_TEXT, CIN}) {
            assertNotUtf8(text, text.getBytes(StandardCharsets.UTF_16LE), 1);
            assertNotUtf8(text, text.getBytes(StandardCharsets.UTF_16BE), 1);
        }
    }

    @Test
    public void encoding_big5KeepsTheOldTable() throws Exception {
        Charset big5 = Charset.forName("Big5");
        assertNotUtf8(CIN, CIN.getBytes(big5), 1);
        assertNotUtf8(LIME_TEXT, LIME_TEXT.getBytes(big5), 1);
        // The first word is valid UTF-8 by chance.
        assertNotUtf8(CIN, bytes("%chardef begin\nabc \u00C4\u00A3\nabd \u00B7\u0073\n%chardef end\n"), 3);
        assertNotUtf8(LIME_TEXT, bytes("abc|\u00C4\u00A3\nabd|\u00B7\u0073\n"), 2);
    }

    @Test
    public void encoding_oneWrongLineKeepsTheOldTable() throws Exception {
        assertNotUtf8(CIN, bytes("%chardef begin\nabc a\nabd \u00A4\u00EB\nabe b\n%chardef end\n"), 3);
        assertNotUtf8(LIME_TEXT, bytes("abc|a\nabd|\u00A4\u00EB\nabe|b\n"), 2);
        // The last line has no end, and its last character is not complete.
        assertNotUtf8(LIME_TEXT, bytes("abc|a\nabd|\u00E6\u009C"), 2);
    }

    @Test
    public void encoding_wrongByteInCommentKeepsTheOldTable() throws Exception {
        assertNotUtf8(CIN, bytes("%chardef begin\nabc a\n# \u00B5\u00F9\nabd b\n%chardef end\n"), 3);
        assertNotUtf8(LIME_TEXT, bytes("abc|a\n# \u00B5\u00F9\nabd|b\n"), 2);
    }

    @Test
    public void encoding_nulKeepsTheOldTable() throws Exception {
        assertNotUtf8(CIN, bytes("%chardef begin\nabc a\nabd b\u0000\n%chardef end\n"), 3);
        assertNotUtf8(LIME_TEXT, bytes("abc|a\nabd|b\u0000\n"), 2);
    }

    @Test
    public void encoding_utf8WithBomIsImported() throws Exception {
        // The tag in the first line counts too.
        String[][] files = {{"name.cin", CIN, "好"}, {"begin.cin", "%chardef begin\nabc 木\nabd 舊\n%chardef end\n", null},
                {"name.lime", "@cname@|好\n" + LIME_TEXT, "好"}, {"words.lime", LIME_TEXT, null}};
        for (String[] file : files) {
            importText(file(file[0], text("\uFEFF" + file[1])));

            assertNoError();
            assertEquals(file[0], Arrays.asList("abc|木|0", "abd|舊|0"), words());
            if (file[2] != null) {
                assertEquals(file[0], Collections.singletonList(file[2]),
                        rows("select desc from im where code='custom' and title='name'"));
            }
        }
    }

    /** Emoji and other characters above U+FFFF, also joined ones, come back from an export of LIME. */
    @Test
    public void encoding_exportOfLimeIsImported() throws Exception {
        String[] special = {"😀", "👨‍👩‍👧", "𠮷", "a|b"};
        for (String word : special) datasource.addOrUpdateMappingRecord(TABLE, "zzr", word, 1);
        List<String> before = words();
        assertEquals(special.length + 1, before.size());
        File export = new File(dir, "export.lime");
        assertTrue(server.exportTxtTable(TABLE, export, datasource.getImConfigList(TABLE, ""), null));

        datasource.clearTable(TABLE);
        importText(export);

        assertNoError();
        assertEquals(before, words());
    }

    private void assertNotUtf8(String kind, byte[] content, int line) throws Exception {
        File source = file(CIN.equals(kind) ? "other.cin" : "other.lime", content);
        for (boolean keepLearned : new boolean[]{false, true}) {
            importText(source, keepLearned);
            assertUserDataComplete();
            assertEquals(source.getName(), Collections.singletonList(
                    context.getString(R.string.error_import_not_utf8, line)), view.errors);
            assertNoSuccessMessage();
            write(source, content); // LIME deletes its own copies.
        }
    }

    /** One byte for each character */
    private static byte[] bytes(String content) {
        return content.getBytes(StandardCharsets.ISO_8859_1);
    }

    @Test
    public void importOfGoodTextReplacesTheTable() throws Exception {
        importText(goodText());

        assertEquals(Arrays.asList("abc|新", "abd|舊"),
                rows("select code || '|' || word from custom order by code"));
        assertNoError();
    }

    @Test
    public void fault6_importOfZipWithSeveralDatabasesIsRefused() throws Exception {
        File several = new File(dir, "several.limedb");
        try (ZipOutputStream out = new ZipOutputStream(new FileOutputStream(several))) {
            addEntry(out, "first.db", goodMappingDatabase());
            addEntry(out, "second.db", goodMappingDatabase());
        }
        assertImportRefused(several, TABLE);
    }

    // ---------------------------------------------------------------- related words: faults 8 and 14

    /** iOS writes basescore before score. The columns must be matched by name. */
    @Test
    public void fault8_importOfRelatedFromIosKeepsBothScoresApart() throws Exception {
        importRelated(relatedDatabase("basescore integer, score integer",
                "insert into related (pword, cword, score, basescore) values ('甲', '乙', 5, 100)"));

        assertEquals(Collections.singletonList("5|100"),
                rows("select score || '|' || basescore from related where pword='甲' and cword='乙'"));
        assertNoError();
    }

    /** After the restore of an iOS backup the live tables have the iOS column order. */
    @Test
    public void fault8_exportFromDatabaseWithIosColumnOrderKeepsTheValues() throws Exception {
        try (SQLiteDatabase db = openLive()) {
            db.execSQL("drop table related");
            db.execSQL("create table related (_id integer primary key autoincrement, pword text, cword text,"
                    + " basescore integer default 0, score integer default 0)");
            db.execSQL("insert into related (pword, cword, score, basescore) values ('甲', '乙', 5, 100)");
            db.execSQL("drop table custom");
            db.execSQL("create table custom (_id integer primary key autoincrement, code text, word text,"
                    + " score integer default 0, basescore integer default 0, code3r text)");
            db.execSQL("insert into custom (code, word, score, basescore) values ('zzq', '測試', 7, 3)");
        }
        datasource.openDBConnection(true);

        File related = server.exportZippedDbRelated(new File(dir, "related.limedb"), null);
        assertNotNull(related);
        assertEquals(Collections.singletonList("5|100"), rows(unzipSingle(related),
                "select score || '|' || basescore from related where pword='甲' and cword='乙'"));

        File table = server.exportZippedDb(TABLE, new File(dir, "custom.limedb"), null);
        assertNotNull(table);
        assertEquals(Collections.singletonList("zzq|測試|7|3"), rows(unzipSingle(table),
                "select code || '|' || word || '|' || score || '|' || basescore from custom"));
    }

    @Test
    public void fault14_importOfRelatedKeepsLearnedAndAddedPairs() throws Exception {
        importRelated(relatedDatabase("score integer, basescore integer",
                "insert into related (pword, cword, score, basescore) values ('甲', '乙', 0, 100)",
                // The user picked this pair more often than the file says.
                "insert into related (pword, cword, score, basescore) values ('萊', '姆', 2, 50)"));

        assertEquals(Arrays.asList("甲乙|0|100", "萊加|0|0", "萊姆|9|50"),
                rows("select pword || cword || '|' || score || '|' || basescore from related"
                        + " where pword in ('甲', '萊') order by pword || cword"));
        // Words of LIME itself that the user never picked are replaced, not mixed with the file.
        assertEquals(3, Integer.parseInt(rows("select count(*) from related").get(0)));
        assertNoError();
    }

    /** The pick waits for the import. Afterwards the number of its row belongs to another pair. */
    @Test
    public void pickedRelatedPair_keepsItsScoreIfAnImportReplacesTheTable() throws Exception {
        replaceRelatedDuring(picked -> datasource.addScore(picked));
    }

    /** The pairs of an input are learned at its end, also in the background. */
    @Test
    public void learnedRelatedPair_keepsItsScoreIfAnImportReplacesTheTable() throws Exception {
        // The score of this pair was kept in the memory by its row number.
        assertEquals(10, datasource.addOrUpdateRelatedPhraseRecord("萊", "姆"));
        replaceRelatedDuring(picked -> datasource.addOrUpdateRelatedPhraseRecord("萊", "茵"), "加|0", "姆|5", "茵|4");
    }

    /** A pair that the new table does not have must not raise another one. */
    @Test
    public void pickedRelatedPair_thatTheImportRemovedRaisesNoOther() {
        Mapping picked = datasource.isRelatedPhraseExist("萊", "姆");
        try (SQLiteDatabase db = openLive()) {
            db.execSQL("delete from related where pword = '萊'");
            db.execSQL("insert into related (_id, pword, cword, score) values (?, '萊', '茵', 3)", new Object[]{picked.getId()});
        }
        datasource.addScore(picked);
        assertEquals(Collections.singletonList("茵|3"), pairsOfLai());
    }

    /**
     * The same cases as testLearnedPairsOfEveryKindOfPick on iOS. 甲乙 is a typed word, 甲乙>丙 the suggestion 丙 after 甲乙, and
     * =cl are typed keys. The pair of a suggestion rises at the pick, and each two words are a pair at the end of the input.
     */
    @Test
    public void learnedPairsOfEveryKindOfPick() throws Exception {
        String start = "甲乙丙5 乙丁5 丙戊5";
        String[][] cases = {
                {"甲乙 甲乙>丙", "on", "甲乙丙6 乙丁5 丙戊5", "甲乙丙7 乙丁5 丙戊5"},
                {"甲乙 甲乙>丁", "on", "甲乙丙5 乙丁6 丙戊5", "甲乙丙5 乙丁6 丙戊5 甲乙丁1"},
                {"甲乙 甲乙>丙 丙>戊", "on", "甲乙丙6 乙丁5 丙戊6", "甲乙丙7 乙丁5 丙戊7"},
                {"甲乙>丙", "on", "甲乙丙6 乙丁5 丙戊5", "甲乙丙6 乙丁5 丙戊5"},
                {"甲乙>丙 己", "on", "甲乙丙6 乙丁5 丙戊5", "甲乙丙6 乙丁5 丙戊5 丙己1"},
                {"甲乙>丙 =cl", "on", "甲乙丙6 乙丁5 丙戊5", "甲乙丙6 乙丁5 丙戊5"},
                {"甲乙 丙", "on", start, "甲乙丙6 乙丁5 丙戊5"},
                {"甲乙 己", "on", start, start + " 甲乙己1"},
                {"甲乙 =cl", "on", start, start},
                // Without 啟動自建關聯字 LIME makes no pairs, but a pick still counts, as in the table of the input method.
                {"甲乙 甲乙>丙", "off", "甲乙丙6 乙丁5 丙戊5", "甲乙丙6 乙丁5 丙戊5"},
                {"甲乙 丙", "off", start, start},
        };
        SharedPreferences prefs = PreferenceManager.getDefaultSharedPreferences(context);
        boolean had = prefs.contains("candidate_suggestion"), old = prefs.getBoolean("candidate_suggestion", true);
        SearchServer search = new SearchServer(context);
        search.setTableName(TABLE, false, false);
        search.clear();
        try {
            for (String[] test : cases) {
                assertTrue(prefs.edit().putBoolean("candidate_suggestion", test[1].equals("on")).commit());
                try (SQLiteDatabase db = openLive()) {
                    db.execSQL("delete from related");
                    db.execSQL("insert into related (_id, pword, cword, score) values"
                            + " (1, '甲乙', '丙', 5), (2, '乙', '丁', 5), (3, '丙', '戊', 5)");
                }
                search.initialCache();
                List<Mapping> picks = new ArrayList<>();
                for (String pick : test[0].split(" ")) picks.add(picked(search, pick));
                runAndJoin(() -> {
                    for (Mapping pick : picks) search.learnRelatedPhraseAndUpdateScore(pick);
                    return null;
                });
                String name = test[0] + ", " + test[1];
                assertEquals("at the pick: " + name, test[2], learnedPairs());
                runAndJoin(() -> {
                    search.postFinishInput();
                    return null;
                });
                assertEquals("at the end: " + name, test[3], learnedPairs());
            }
        } finally {
            SharedPreferences.Editor editor = prefs.edit();
            if (had) editor.putBoolean("candidate_suggestion", old);
            else editor.remove("candidate_suggestion");
            assertTrue(editor.commit());
        }
    }

    private static Mapping picked(SearchServer search, String pick) throws Exception {
        String[] parts = pick.split(">");
        if (parts.length == 2) {
            for (Mapping shown : search.getRelatedByWord(parts[0], false)) if (parts[1].equals(shown.getWord())) return shown;
            throw new AssertionError("not listed: " + pick);
        }
        boolean isKeys = pick.startsWith("=");
        Mapping typed = new Mapping();
        typed.setWord(isKeys ? pick.substring(1) : pick);
        typed.setCode(isKeys ? pick.substring(1) : "zz");
        if (isKeys) typed.setComposingCodeRecord();
        else typed.setExactMatchToCodeRecord();
        return typed;
    }

    private String learnedPairs() {
        return String.join(" ", rows("select pword || cword || score from related order by _id"));
    }

    /** The learning has threads without a name. */
    private static void runAndJoin(java.util.concurrent.Callable<Void> step) throws Exception {
        Set<Thread> before = Thread.getAllStackTraces().keySet();
        step.call();
        for (Thread thread : Thread.getAllStackTraces().keySet()) {
            if (!before.contains(thread) && thread.getName().startsWith("Thread-")) thread.join(5_000);
        }
    }

    private interface Learning {
        void learn(Mapping picked);
    }

    private void replaceRelatedDuring(Learning learning) throws Exception {
        replaceRelatedDuring(learning, "加|0", "姆|6", "茵|3");
    }

    private void replaceRelatedDuring(Learning learning, String... expected) throws Exception {
        Mapping picked = datasource.isRelatedPhraseExist("萊", "姆");
        Thread learner = new Thread(() -> learning.learn(picked));
        datasource.holdDBConnection();
        try {
            learner.start();
            long end = SystemClock.elapsedRealtime() + 3_000;
            while (learner.getState() != Thread.State.TIMED_WAITING && SystemClock.elapsedRealtime() < end) SystemClock.sleep(10);
            assertEquals("the learning must wait for the import", Thread.State.TIMED_WAITING, learner.getState());
            try (SQLiteDatabase db = openLive()) {
                db.beginTransaction();
                db.execSQL("delete from related where pword = '萊'");
                db.execSQL("insert into related (_id, pword, cword, score) values (?, '萊', '茵', 3)", new Object[]{picked.getId()});
                db.execSQL("insert into related (pword, cword, score) values ('萊', '加', 0), ('萊', '姆', 5)");
                db.setTransactionSuccessful();
                db.endTransaction();
            }
        } finally {
            datasource.unHoldDBConnection();
            learner.join(20_000);
        }
        assertFalse(learner.isAlive());
        assertEquals(Arrays.asList(expected), pairsOfLai());
    }

    private List<String> pairsOfLai() {
        return rows("select cword || '|' || score from related where pword = '萊' and cword in ('加', '姆', '茵') order by cword");
    }

    /** The table of LIME 6 can come before {@code lime.db} has it. A file import must know its numbers too. */
    @Test
    public void importOfRelatedKnowsTheNumbersOfEveryReleasedTable() throws Exception {
        List<Integer> numbers = releasedNumbers("符\t合\t");
        assertTrue("the old and the new table have another number", numbers.size() > 1);
        int own = Collections.max(numbers) + 1;
        numbers.add(own);

        for (int number : numbers) {
            putRelated("符", new Object[][]{{"合", number}});
            importRelated(relatedDatabase("score integer, basescore integer",
                    "insert into related (pword, cword, score, basescore) values ('甲', '乙', 0, 100)"));
            assertEquals(number == own ? Collections.singletonList("" + own) : Collections.emptyList(),
                    rows("select basescore from related where pword='符'"));
        }
        assertNoError();
    }

    private List<Integer> releasedNumbers(String pair) throws IOException {
        List<Integer> numbers = new ArrayList<>();
        try (java.io.BufferedReader reader = new java.io.BufferedReader(new java.io.InputStreamReader(
                new java.util.zip.GZIPInputStream(context.getResources().openRawResource(R.raw.related_released)),
                java.nio.charset.StandardCharsets.UTF_8))) {
            for (String line; (line = reader.readLine()) != null; ) {
                if (line.startsWith(pair)) numbers.add(Integer.parseInt(line.substring(pair.length())));
            }
        }
        return numbers;
    }

    @Test
    public void addedRelatedPair_neverLowersTheLearnedScore() {
        ManageImController manage = new ManageImController(new SearchServer(context));
        manage.addRelatedPhrase("萊", "姆", 1);
        manage.addRelatedPhrase("萊", "加", 3);
        manage.addRelatedPhrase("萊", "茵", 2);

        assertEquals(Arrays.asList("加|3", "姆|9", "茵|2"),
                rows("select cword || '|' || score from related where pword='萊' and cword in ('姆', '加', '茵')"
                        + " order by cword"));
    }

    @Test
    public void fault14_importOfDefaultRelatedKeepsLearnedPairs() throws Exception {
        controller.importDbDefaultRelated();
        settle();

        assertRelatedOfUserComplete();
        assertTrue(Integer.parseInt(rows("select count(*) from related").get(0)) > 60_000);
        assertNoError();
    }

    // ---------------------------------------------------------------- 匯入預設字庫 with the new related table

    /*
     * The words after 符. OLD has the numbers of the table that LIME released since 2015. NEW is made up:
     * the new table has another scale, so a number of one table has no meaning in the other.
     */
    private static final Object[][] OLD = {
            {"合", 6}, {"號", 5}, {"碼", 4}, {"咒", 3}, {"拉迪沃斯托克", 2}, {"號消費論", 1}};
    private static final Object[][] NEW = {
            {"合", 900}, {"號", 700}, {"甲", 500}, {"碼", 300}, {"乙", 200}, {"咒", 100}};

    /** A later LIME would take a pair that kept its old number for an edit of the user. */
    @Test
    public void defaultRelated_pairWithTheOldNumberGetsTheNewNumber() throws Exception {
        putRelated("符", OLD);
        // The released table has this pair two times.
        putRelated("回", new Object[][]{{"來", 97}, {"來", 27}});
        setRelated("號", "score=2");

        for (int i = 0; i < 2; i++) {
            importNewDefaultRelated();

            assertEquals("score and number", Arrays.asList(
                    "合|0|900", "號|2|700", "甲|0|500", "碼|0|300", "乙|0|200", "咒|0|100"), newPairs());
            assertEquals(Collections.singletonList("800"),
                    rows("select basescore from related where pword='回' and cword='來'"));
        }
    }

    @Test
    public void defaultRelated_pairWithANumberOfTheUserKeepsItsPlace() throws Exception {
        putRelated("符", OLD);
        setRelated("咒", "basescore=9, score=2");
        setRelated("合", "basescore=1");

        importNewDefaultRelated();

        assertEditsKeptTheirPlace();
        // The same again must not change anything.
        importNewDefaultRelated();
        assertEditsKeptTheirPlace();
    }

    private void assertEditsKeptTheirPlace() {
        assertEquals("first stays first, last stays last",
                Arrays.asList("咒", "號", "甲", "碼", "乙", "合"), newPairsInOrder());
        assertEquals("the other pairs get the new number", Arrays.asList("700", "500", "300", "200"),
                rows("select basescore from related where pword='符' and cword in ('號', '甲', '碼', '乙')"
                        + " order by basescore desc"));
        assertEquals("the uses stay", Collections.singletonList("2"),
                rows("select score from related where pword='符' and cword='咒'"));
        // Only a number that no supplied table has for the pair shows a later LIME that it is an edit.
        assertEquals(Collections.singletonList("0"), rows("select count(*) from related where pword='符'"
                + " and ((cword='咒' and basescore in (3, 100)) or (cword='合' and basescore in (6, 900)))"));
    }

    @Test
    public void defaultRelated_mixOfOldAndNewPairs() throws Exception {
        putRelated("符", new Object[][]{
                {"合", 900}, {"甲", 500}, {"碼", 300},       // new
                {"號", 5}, {"咒", 3},                        // released
                {"乙", 600}});                               // from the user, who saw it in the second place
        setRelated("咒", "score=4");

        importNewDefaultRelated();

        assertEquals(Arrays.asList("合", "乙", "號", "甲", "碼", "咒"), newPairsInOrder());
        assertEquals("score and number", Arrays.asList(
                "合|0|900", "號|0|700", "甲|0|500", "碼|0|300", "咒|4|100"),
                rows("select cword || '|' || score || '|' || basescore from related"
                        + " where pword='符' and cword<>'乙' and cword in " + NEW_WORDS + " order by basescore desc"));
    }

    /*
     * The number of an edited pair must not be a number that the released or the new table has for this
     * pair: a later LIME would take the pair for a supplied one. The released numbers here are
     * 合 6, 號 5, 碼 4 and 咒 3. Each list below is the complete result, from the first word to the last.
     */

    @Test
    public void editedRelated_calculatedNumberIsTheReleasedOne() throws Exception {
        // One above 合 is 3, the released number of 咒.
        assertNumbers(new Object[][]{{"咒", 9}, {"合", 6}, {"號", 5}},
                new Object[][]{{"合", 2}, {"號", 1}, {"咒", 40}},
                "咒|4", "合|2", "號|1");
        // One below 碼 is 6, the released number of 合. The user moved 合 down, so the next one is lower.
        assertNumbers(new Object[][]{{"號", 5}, {"碼", 4}, {"合", 1}},
                new Object[][]{{"號", 10}, {"碼", 7}, {"合", 20}},
                "號|10", "碼|7", "合|5");
    }

    @Test
    public void editedRelated_calculatedNumberIsTheNewOne() throws Exception {
        // One above 合 is 21.
        assertNumbers(new Object[][]{{"咒", 9}, {"合", 6}, {"號", 5}},
                new Object[][]{{"合", 20}, {"號", 10}, {"咒", 21}},
                "咒|22", "合|20", "號|10");
        // A pair that the user moved down does not go above its new number, and it cannot have this number.
        assertNumbers(new Object[][]{{"號", 5}, {"碼", 4}, {"合", 1}},
                new Object[][]{{"號", 10}, {"碼", 8}, {"合", 3}},
                "號|10", "碼|8", "合|2");
    }

    @Test
    public void editedRelated_nextNumberIsTakenToo() throws Exception {
        // Between 合 and 碼: 3 is the released number of 咒, and 4 the new one.
        assertNumbers(new Object[][]{{"合", 6}, {"咒", 5}, {"碼", 4}},
                new Object[][]{{"合", 8}, {"碼", 2}, {"咒", 4}},
                "合|8", "咒|5", "碼|2");
        // Only 3 is between them, and 4 belongs to 合. The nearest free number is one place higher.
        assertNumbers(new Object[][]{{"合", 6}, {"咒", 5}, {"碼", 4}},
                new Object[][]{{"合", 4}, {"碼", 2}, {"咒", 30}},
                "咒|5", "合|4", "碼|2");
        // Two edits: 碼 cannot have 3 (new) or 4 (released), and 咒 must stay before it.
        assertNumbers(new Object[][]{{"咒", 9}, {"碼", 8}, {"合", 6}, {"號", 5}},
                new Object[][]{{"合", 2}, {"號", 1}, {"碼", 3}, {"咒", 40}},
                "咒|6", "碼|5", "合|2", "號|1");
    }

    /** An edited pair that only the released table has (its number is 2), and a pair that the user added. */
    @Test
    public void editedRelated_pairThatTheNewTableDoesNotHaveKeepsItsPlace() throws Exception {
        assertNumbers(new Object[][]{{"拉迪沃斯托克", 9}, {"水", 8}, {"合", 6}, {"號", 5}},
                new Object[][]{{"合", 90}, {"號", 70}},
                "拉迪沃斯托克|92", "水|91", "合|90", "號|70");
    }

    /** The complete released table, and a made-up new table with half of its pairs and another scale. */
    @Test
    public void editedRelated_wholeTableKeepsAllEditsAndLearnedScores() throws Exception {
        File supplied = file("whole-table.db", defaultDatabase());
        try (SQLiteDatabase db = SQLiteDatabase.openDatabase(supplied.getPath(), null, SQLiteDatabase.OPEN_READWRITE)) {
            db.execSQL("delete from related where cword is null or _id % 2 = 1 or _id not in"
                    + " (select min(_id) from related group by pword, cword)");
            db.execSQL("update related set basescore = basescore * 7 + 1000, score = 0");
        }
        try (SQLiteDatabase db = openLive()) {
            // Above all numbers of both tables.
            db.execSQL("update related set basescore = 900000 where _id % 500 < 2 and cword is not null");
            db.execSQL("update related set score = 3 where _id % 100 = 7");
        }
        String pairs = "select count(*) from (select distinct pword, cword from related)";
        String learned = "select count(*) from (select distinct pword, cword from related where score > 0)";
        String edits = "select pword || char(9) || cword from related where basescore = 900000 order by 1";
        List<String> pairsBefore = rows(pairs);
        List<String> learnedBefore = rows(learned);
        List<String> editsBefore = rows(edits);
        assertTrue(editsBefore.size() > 200);

        server.importDbRelated(supplied);

        assertEquals("no pair is lost", pairsBefore, rows(pairs));
        assertEquals("no learned score is lost", learnedBefore, rows(learned));
        List<String> all = rows("select pword || char(9) || cword || char(9) || basescore from related"
                + " where cword is not null order by 1");
        Set<String> now = new HashSet<>(all);
        List<String> known = rows(supplied, "select pword || char(9) || cword || char(9) || basescore from related");
        Set<String> edited = new HashSet<>(editsBefore);
        for (String row : known) {
            boolean isEdit = edited.contains(row.substring(0, row.lastIndexOf('\t')));
            assertEquals("only the edits have a number of their own: " + row, !isEdit, now.contains(row));
        }

        server.importDbRelated(supplied);
        assertEquals("the same import again changes nothing", all, rows(
                "select pword || char(9) || cword || char(9) || basescore from related"
                + " where cword is not null order by 1"));
    }

    /** The list of released numbers has those of the new table too. They are no sign that the user changed a pair. */
    @Test
    public void defaultRelated_learnedPairOfTheNewTableGetsItsNumber() throws Exception {
        List<Integer> numbers = releasedNumbers("符\t合規定\t");
        assertEquals("only the new table has this pair", 1, numbers.size());
        putRelated("符", new Object[][]{{"合規定", 0}, {"合", 6}});
        setRelated("合規定", "score=2");

        importDefaultRelated(new Object[][]{{"合規定", numbers.get(0)}, {"合", 900}});

        assertEquals(Arrays.asList("合|0|900", "合規定|2|" + numbers.get(0)), rows("select cword || '|' || score"
                + " || '|' || basescore from related where pword='符' order by score"));
    }

    private void assertNumbers(Object[][] before, Object[][] supplied, String... expected) throws Exception {
        putRelated("符", before);
        for (String time : new String[]{"first import", "second import"}) {
            importDefaultRelated(supplied);
            assertEquals(time, Arrays.asList(expected), rows("select cword || '|' || basescore from related"
                    + " where pword='符' order by basescore desc, _id"));
        }
    }

    private static final String NEW_WORDS = "('合', '號', '甲', '碼', '乙', '咒')";

    private List<String> newPairs() {
        return rows("select cword || '|' || score || '|' || basescore from related where pword='符' and cword in "
                + NEW_WORDS + " order by basescore desc");
    }

    private List<String> newPairsInOrder() {
        return rows("select cword from related where pword='符' and cword in " + NEW_WORDS
                + " order by basescore desc");
    }

    /** Puts these pairs in the place of all pairs with this first word. */
    private void putRelated(String first, Object[][] pairs) {
        try (SQLiteDatabase db = openLive()) {
            db.execSQL("delete from related where pword=?", new Object[]{first});
            for (Object[] pair : pairs) {
                db.execSQL("insert into related (pword, cword, score, basescore) values (?, ?, 0, ?)",
                        new Object[]{first, pair[0], pair[1]});
            }
        }
    }

    private void setRelated(String second, String values) {
        try (SQLiteDatabase db = openLive()) {
            db.execSQL("update related set " + values + " where pword='符' and cword=?", new Object[]{second});
        }
    }

    /** The button gives the default database to the same method. The file here has only a few pairs of it. */
    private void importNewDefaultRelated() throws Exception {
        importDefaultRelated(NEW, "insert into related (pword, cword, score, basescore) values ('回', '來', 0, 800)");
    }

    private void importDefaultRelated(Object[][] pairs, String... more) throws Exception {
        List<String> inserts = new ArrayList<>(Arrays.asList(more));
        for (Object[] pair : pairs) {
            inserts.add("insert into related (pword, cword, score, basescore) values ('符', '"
                    + pair[0] + "', 0, " + pair[1] + ")");
        }
        server.importDbRelated(file("default" + SystemClock.elapsedRealtimeNanos() + ".db",
                relatedDatabase("score integer default 0 not null, basescore integer default 0",
                        inserts.toArray(new String[0]))));
    }

    // ---------------------------------------------------------------- a damaged database of LIME itself

    @Test
    public void damagedLiveDatabaseIsKeptAndLimeStarts() throws Exception {
        withoutFilesAside(() -> {
            File live = liveFile();
            File aside = asideFile("damaged");
            byte[] first = noise(20_001);
            assertStartsWithDefault(live, first);
            assertArrayEquals("the damaged file stays", first, readFile(aside));
            assertTrue("the user must see it", LimeDB.hasDamageNotice(context));

            // A cut off file is damaged too, and the first one still stays.
            byte[] second = noise(5_000);
            assertStartsWithDefault(live, second);
            assertArrayEquals("the first damaged file stays", first, readFile(aside));
            assertArrayEquals("the newest damaged file stays", second, readFile(asideFile("damaged2")));
            assertStartsWithDefault(live, noise(20_003));
            assertArrayEquals("the first damaged file stays", first, readFile(aside));
        });
    }

    /** LIME until 6.1.38 restored the database of another app, and then stopped at each start. */
    @Test
    public void foreignLiveDatabaseIsKeptAndLimeStarts() throws Exception {
        withoutFilesAside(() -> {
            byte[] damaged = noise(20_001);
            assertStartsWithDefault(liveFile(), damaged);
            int count = 0;
            for (int version : new int[]{1, 104, 105, 106}) {
                LimeDB.clearDamageNotice(context);
                byte[] foreign = foreignDatabase(version);
                assertStartsWithDefault(liveFile(), foreign);
                File aside = foreignFile(++count);
                assertArrayEquals("the file of version " + version + " stays", foreign, readFile(aside));
                assertTrue("the user must see it", LimeDB.hasDamageNotice(context));
            }
            assertArrayEquals("the first one stays", foreignDatabase(1), readFile(foreignFile(1)));
            assertArrayEquals("the damaged one stays", damaged, readFile(asideFile("damaged")));
        });
    }

    /** Each one is a database that a restore accepts too. */
    @Test
    public void oldDatabaseOfLimeIsNeverSetAside() throws Exception {
        withoutFilesAside(() -> {
            for (int version : new int[]{77, 101, 102, 103, 104, 105, 106}) {
                String[] changes = version == 77 ? new String[]{
                        "drop table cj4", "drop table tricode", "drop table emoji_data", "drop table emoji_user",
                        "drop table emoji_fts", "drop table dictionary", "drop table custom", "drop table related",
                        "create table custom (_id integer primary key autoincrement, code text, word text, score integer)",
                        "create table related (_id integer primary key autoincrement, pword text, cword text,"
                                + " score integer, user_score integer)"} : new String[0];
                byte[] old = realDatabase(version, changes);
                datasource.close();
                write(liveFile(), old);

                assertTrue("version " + version, datasource.openDBConnection(true));

                assertEquals("version " + version, Collections.singletonList("舊詞"),
                        rows("select word from custom where code='old'"));
                assertEquals("version " + version, Collections.singletonList("1"),
                        rows("select count(*) from related where pword='舊' and cword='詞'"));
                assertNothingAside();
            }
        });
    }

    /** While another connection writes, LIME cannot look into the file. That says nothing about the file. */
    @Test
    public void lockedDatabaseIsNeverSetAside() throws Exception {
        withoutFilesAside(() -> {
            for (byte[] content : new byte[][]{realDatabase(105), realDatabase(104), foreignDatabase(1)}) {
                datasource.close();
                write(liveFile(), content);
                try (SQLiteDatabase other = openLive()) {
                    // With a WAL, reading would not have to wait.
                    try (Cursor mode = other.rawQuery("pragma journal_mode = delete", null)) {
                        assertTrue(mode.moveToFirst());
                        assertEquals("delete", mode.getString(0));
                    }
                    other.beginTransaction();
                    try {
                        // Android sees the lock either when it opens the file or at the first query.
                        assertFalse("the database must be locked", datasource.openDBConnection(true));
                    } catch (SQLiteDatabaseLockedException expected) {
                        Log.i("DataSafetyTest", "locked", expected);
                    } finally {
                        other.endTransaction();
                    }
                }
                assertArrayEquals("the same file is still there", content, readFile(liveFile()));
                assertNothingAside();
            }
        });
    }

    /** The keyboard and the settings start at the same time, each with its own LimeDB. */
    @Test
    public void onlyOneOfTwoStartsSetsTheForeignDatabaseAside() throws Exception {
        withoutFilesAside(() -> {
            for (int round = 1; round <= 5; round++) {
                byte[] foreign = foreignDatabase(1);
                datasource.close();
                write(liveFile(), foreign);
                CountDownLatch start = new CountDownLatch(1);
                List<Throwable> errors = Collections.synchronizedList(new ArrayList<>());
                Thread[] threads = new Thread[2];
                for (int i = 0; i < threads.length; i++) {
                    threads[i] = new Thread(() -> {
                        try {
                            await(start);
                            assertTrue(new LimeDB(context).openDBConnection(false));
                        } catch (Throwable e) {
                            errors.add(e);
                        }
                    });
                    threads[i].start();
                }
                start.countDown();
                for (Thread thread : threads) thread.join();

                assertEquals(Collections.emptyList(), errors);
                assertArrayEquals(foreign, readFile(foreignFile(round)));
                assertFalse("only one file is set aside", foreignFile(round + 1).exists());
                assertFalse("no default database is set aside", asideFile("damaged").exists());
                assertTrue(datasource.openDBConnection(true));
                assertTrue(Integer.parseInt(rows("select count(*) from related").get(0)) > 60_000);
            }
        });
    }

    /** On a full storage, the default database cannot come in. It comes at a later start, and nothing is lost. */
    @Test
    public void foreignDatabaseOnAFullStorageIsKeptAndLimeStartsLater() throws Exception {
        withoutFilesAside(() -> {
            byte[] foreign = foreignDatabase(1);
            datasource.close();
            write(liveFile(), foreign);
            // A folder that is not empty is in the way of the new file.
            File inTheWay = new File(liveFile().getPath() + ".default_tmp");
            File content = new File(inTheWay, "x");
            assertTrue(inTheWay.mkdir() && content.createNewFile());
            try {
                for (int start = 0; start < 2; start++) assertFalse(datasource.openDBConnection(true));
                assertArrayEquals(foreign, readFile(foreignFile(1)));
            } finally {
                assertTrue(content.delete());
                inTheWay.delete();
            }
            assertTrue(datasource.openDBConnection(true));
            assertTrue(Integer.parseInt(rows("select count(*) from related").get(0)) > 60_000);
            assertTrue("the user must see it", LimeDB.hasDamageNotice(context));
            assertFalse(foreignFile(2).exists());
        });
    }

    /** If LIME is stopped after the file is moved, the user must still learn it at the next start. */
    @Test
    @SuppressWarnings("deprecation") // The new constructor needs API 29.
    public void noticeComesBeforeTheFileIsMoved() throws Exception {
        withoutFilesAside(() -> {
            for (byte[] content : new byte[][]{noise(20_001), noise(5_000), foreignDatabase(1)}) {
                LimeDB.clearDamageNotice(context);
                List<String> events = Collections.synchronizedList(new ArrayList<>());
                FileObserver observer = new FileObserver(context.getNoBackupFilesDir().getPath(),
                        FileObserver.CREATE | FileObserver.MOVED_TO) {
                    @Override public void onEvent(int event, String path) {
                        if (path != null) events.add(path);
                    }
                };
                observer.startWatching();
                try {
                    assertStartsWithDefault(liveFile(), content);
                    long end = SystemClock.elapsedRealtime() + 5_000;
                    while (events.size() < 2 && SystemClock.elapsedRealtime() < end) SystemClock.sleep(50);
                } finally {
                    observer.stopWatching();
                }
                assertEquals("" + events, "database_damaged_notice", events.get(0));
                assertTrue("" + events, events.get(1).startsWith("lime.db."));
            }
        });
    }

    // ---------------------------------------------------------------- needs names that dce97a54 does not have

    @Test
    public void noticeSaysWhetherTheFileIsDamagedOrOfAnotherApp() throws Exception {
        withoutFilesAside(() -> {
            assertEquals(0, LimeDB.damageNoticeText(context));
            assertStartsWithDefault(liveFile(), foreignDatabase(1));
            assertEquals(R.string.database_foreign_notice, LimeDB.damageNoticeText(context));
            assertStartsWithDefault(liveFile(), noise(20_001));
            assertEquals(R.string.database_damaged_notice, LimeDB.damageNoticeText(context));
            LimeDB.clearDamageNotice(context);
            assertEquals(0, LimeDB.damageNoticeText(context));
        });
    }

    // ---------------------------------------------------------------- learning during a long hold

    private static final long LONG_HOLD = 6_000, SHORT_HOLD = 1_000;

    @Test
    public void word_learnedDuringALongHold_isSaved() throws Exception {
        withLearningOn(search -> learnAWord(search, LONG_HOLD));
    }

    @Test
    public void score_learnedDuringALongHold_isSaved() throws Exception {
        withLearningOn(search -> learnAScore(search, LONG_HOLD));
    }

    @Test
    public void pairAtTheEndOfAnInput_duringALongHold_isSaved() throws Exception {
        withLearningOn(search -> learnAPair(search, LONG_HOLD));
    }

    @Test
    public void phrase_learnedDuringALongHold_isSaved() throws Exception {
        withLearningOn(search -> learnAPhrase(search, LONG_HOLD));
    }

    /** The same four steps with a hold that is shorter than 5 seconds. */
    @Test
    public void learning_duringAShortHold_isSaved() throws Exception {
        withLearningOn(search -> {
            learnAWord(search, SHORT_HOLD);
            learnAScore(search, SHORT_HOLD);
            learnAPair(search, SHORT_HOLD);
            learnAPhrase(search, SHORT_HOLD);
        });
    }

    /**
     * The real path: a text import holds the database while it works, and the user picks a related word then.
     * A first import measures the device, so that the second one holds the database for about 12 seconds.
     */
    @Test
    public void pickDuringALongTextImport_isSaved() throws Exception {
        // A text import clears this mark of LIME. It is put back at the end.
        SharedPreferences prefs = PreferenceManager.getDefaultSharedPreferences(context);
        boolean had = prefs.contains("startup_config_version");
        long old = prefs.getLong("startup_config_version", 0L);
        try {
            importAndPick();
        } finally {
            SharedPreferences.Editor editor = prefs.edit();
            if (had) editor.putLong("startup_config_version", old);
            else editor.remove("startup_config_version");
            assertTrue(editor.commit());
        }
    }

    private void importAndPick() throws Exception {
        withLearningOn(search -> {
            int probeRows = 50_000;
            long probe = importWhileHeld(generatedTable(probeRows), probeRows, null);
            int rowCount = (int) Math.min(1_500_000, probeRows * 12_000L / Math.max(probe, 200));
            Mapping pair = datasource.isRelatedPhraseExist("萊", "姆");
            long held = importWhileHeld(generatedTable(rowCount), rowCount,
                    () -> search.learnRelatedPhraseAndUpdateScore(pair));
            Assume.assumeTrue("the import of " + rowCount + " rows held the database for only " + held + " ms",
                    held > 5_500);
            assertEquals("a pick during the import", Collections.singletonList("10"),
                    rows("select score from related where pword = '萊' and cword = '姆'"));
        });
    }

    /** A runtime built phrase that the user picks becomes a word of the table. */
    private void learnAWord(SearchServer search, long hold) throws Exception {
        Mapping built = new Mapping();
        built.setWord("詞組");
        built.setCode("zzr");
        built.setRuntimeBuiltPhraseRecord();
        List<Pair<Mapping, String>> chain = new ArrayList<>();
        chain.add(new Pair<>(built, "zzr"));
        List<List<Pair<Mapping, String>>> chains = new ArrayList<>();
        chains.add(chain);
        List<List<Pair<Mapping, String>>> old = SearchServer.suggestionLoL;
        SearchServer.suggestionLoL = chains;
        try {
            learnWhileHeld(hold, () -> {
                search.getRealCodeLength(built, "zzr");
                return null;
            });
        } finally {
            SearchServer.suggestionLoL = old;
        }
        assertEquals("a word learned during the hold", Collections.singletonList("詞組"),
                rows("select word from custom where code = 'zzr'"));
    }

    /** The pick of a word raises its score. */
    private void learnAScore(SearchServer search, long hold) throws Exception {
        Mapping picked = picked(search, "測試");
        learnWhileHeld(hold, () -> {
            search.learnRelatedPhraseAndUpdateScore(picked);
            return null;
        });
        endInput(search);
        assertEquals("a score learned during the hold", Collections.singletonList("8"),
                rows("select score from custom where word = '測試'"));
    }

    /** The input ends while the database is held. */
    private void learnAPair(SearchServer search, long hold) throws Exception {
        Mapping first = picked(search, "龘"), second = picked(search, "靐");
        join(startedBy(() -> {
            search.learnRelatedPhraseAndUpdateScore(first);
            search.learnRelatedPhraseAndUpdateScore(second);
            return null;
        }), 20_000);
        learnWhileHeld(hold, () -> {
            search.postFinishInput();
            return null;
        });
        assertEquals("a pair learned during the hold", Collections.singletonList("靐|1"),
                rows("select cword || '|' || score from related where pword = '龘'"));
    }

    /** Two words without a row number, so the phrase learning has to look up their codes. */
    private void learnAPhrase(SearchServer search, long hold) throws Exception {
        try (SQLiteDatabase db = openLive()) {
            db.execSQL("insert into custom (code, word, score, basescore) values ('zza', '齾', 0, 0), ('zzb', '齉', 0, 0)");
        }
        Mapping first = picked(search, "齾"), second = picked(search, "齉");
        search.addLDPhrase(first, false);
        search.addLDPhrase(second, true);
        learnWhileHeld(hold, () -> {
            search.postFinishInput();
            return null;
        });
        assertEquals("a phrase learned during the hold", Collections.singletonList("齾齉"),
                rows("select word from custom where code = 'zzazzb'"));
    }

    private interface LearningSteps {
        void run(SearchServer search) throws Exception;
    }

    /** Switches both kinds of learning on for the steps, and puts the settings back. */
    private void withLearningOn(LearningSteps steps) throws Exception {
        SharedPreferences prefs = PreferenceManager.getDefaultSharedPreferences(context);
        String[] keys = {"candidate_suggestion", "learn_phrase"};
        boolean[] had = new boolean[keys.length], old = new boolean[keys.length];
        for (int i = 0; i < keys.length; i++) {
            had[i] = prefs.contains(keys[i]);
            old[i] = prefs.getBoolean(keys[i], true);
        }
        try {
            for (String key : keys) assertTrue(prefs.edit().putBoolean(key, true).commit());
            SearchServer search = new SearchServer(context);
            search.setTableName(TABLE, false, false);
            search.clear();
            search.initialCache();
            search.addLDPhrase(null, true); // Picks and phrases that an earlier test left.
            endInput(search);
            try {
                steps.run(search);
            } finally {
                endInput(search); // A pick of the steps must not make a pair in a later test.
            }
        } finally {
            SharedPreferences.Editor editor = prefs.edit();
            for (int i = 0; i < keys.length; i++) {
                if (had[i]) editor.putBoolean(keys[i], old[i]);
                else editor.remove(keys[i]);
            }
            assertTrue(editor.commit());
        }
    }

    private static void endInput(SearchServer search) throws Exception {
        join(startedBy(() -> {
            search.postFinishInput();
            return null;
        }), 20_000);
    }

    /** Holds the database for the given time while the step starts its learning. */
    private void learnWhileHeld(long millis, java.util.concurrent.Callable<Void> step) throws Exception {
        List<Thread> learners;
        datasource.holdDBConnection();
        try {
            learners = startedBy(step);
            SystemClock.sleep(millis);
        } finally {
            datasource.unHoldDBConnection();
        }
        join(learners, 20_000);
    }

    /** The threads without a name that the step started and that still run. */
    private static List<Thread> startedBy(java.util.concurrent.Callable<Void> step) throws Exception {
        Set<Thread> before = Thread.getAllStackTraces().keySet();
        step.call();
        List<Thread> started = new ArrayList<>();
        for (Thread thread : Thread.getAllStackTraces().keySet()) {
            if (!before.contains(thread) && thread.getName().startsWith("Thread-")) started.add(thread);
        }
        return started;
    }

    private static void join(List<Thread> threads, long millis) throws InterruptedException {
        for (Thread thread : threads) {
            thread.join(millis);
            assertFalse("the thread must end", thread.isAlive());
        }
    }

    private File generatedTable(int rowCount) throws IOException {
        File source = new File(dir, "generated" + rowCount + ".lime");
        try (java.io.Writer out = new java.io.BufferedWriter(new java.io.OutputStreamWriter(
                new FileOutputStream(source), StandardCharsets.UTF_8))) {
            for (int i = 0; i < rowCount; i++) out.write("c" + i + "\t詞" + i + "\n");
        }
        return source;
    }

    /** Imports the file, runs the pick as soon as the database is held, and returns how long the hold lasted. */
    private long importWhileHeld(File source, int rowCount, Runnable pick) throws Exception {
        List<Thread> importers = startedBy(() -> {
            server.importTxtTable(source, TABLE, false, null);
            return null;
        });
        long end = SystemClock.elapsedRealtime() + 60_000;
        while (!datasource.isDatabaseOnHold() && SystemClock.elapsedRealtime() < end) SystemClock.sleep(5);
        assertTrue("the import must hold the database", datasource.isDatabaseOnHold());
        long start = SystemClock.elapsedRealtime();
        List<Thread> learners = new ArrayList<>();
        if (pick != null) {
            learners = startedBy(() -> {
                pick.run();
                return null;
            });
        }
        end = start + 600_000;
        while (datasource.isDatabaseOnHold() && SystemClock.elapsedRealtime() < end) SystemClock.sleep(10);
        long held = SystemClock.elapsedRealtime() - start;
        join(learners, 20_000);
        join(importers, 600_000);
        assertEquals(Collections.singletonList(String.valueOf(rowCount)), rows("select count(*) from custom"));
        return held;
    }

    // ---------------------------------------------------------------- helpers for the files that are set aside

    private interface Check {
        void run() throws Exception;
    }

    private void withoutFilesAside(Check test) throws Exception {
        assertNothingAside();
        try {
            LimeDB.clearDamageNotice(context);
            test.run();
        } finally {
            LimeDB.clearDamageNotice(context);
            for (File file : filesAside()) assertTrue(file.delete());
            // On an old LIME the foreign file is still in place.
            replaceLive(context, datasource, defaultDatabase());
        }
    }

    private void assertNothingAside() {
        assertEquals(Collections.emptyList(), Arrays.asList(filesAside()));
    }

    private File[] filesAside() {
        return context.getNoBackupFilesDir().listFiles((folder, name) -> name.startsWith("lime.db."));
    }

    private File asideFile(String suffix) {
        return new File(context.getNoBackupFilesDir(), "lime.db." + suffix);
    }

    private File foreignFile(int number) {
        return asideFile("foreign" + (number == 1 ? "" : number));
    }

    private byte[] foreignDatabase(int version) {
        String name = "foreign" + version + ".db";
        File file = new File(dir, name);
        return readQuietly(file.exists() ? file : database(name, version,
                "create table notes (_id integer primary key, body text)",
                "insert into notes (body) values (hex(randomblob(20000)))"));
    }

    /** The default database with a word of the user and this version. */
    private byte[] realDatabase(int version, String... changes) throws IOException {
        File file = file("real" + SystemClock.elapsedRealtimeNanos() + ".db", defaultDatabase());
        try (SQLiteDatabase db = SQLiteDatabase.openDatabase(file.getPath(), null,
                SQLiteDatabase.OPEN_READWRITE | SQLiteDatabase.NO_LOCALIZED_COLLATORS)) {
            for (String sql : changes) db.execSQL(sql);
            db.execSQL("insert into custom (code, word, score) values ('old', '舊詞', 1)");
            db.execSQL("insert into related (pword, cword, score) values ('舊', '詞', 1)");
            db.setVersion(version);
        }
        return readFile(file);
    }

    private void assertStartsWithDefault(File live, byte[] damaged) throws Exception {
        datasource.close();
        write(live, damaged);
        assertTrue("LIME must start", datasource.openDBConnection(true));
        assertTrue(Integer.parseInt(rows("select count(*) from related").get(0)) > 60_000);
    }

    // ---------------------------------------------------------------- fault 9: the input method in use

    @Test
    public void fault9_backupOfSettingsHasTheInputMethodInUse() throws Exception {
        withInputMethodInUse("custom", prefs -> {
            byte[] manifest = PreferenceBackupAdapter.exportManifestBytes(context);
            assertTrue(prefs.edit().putString("keyboard_list", "phonetic").commit());

            assertTrue(PreferenceBackupAdapter.restoreManifest(context, new ByteArrayInputStream(manifest)));

            assertEquals("custom", prefs.getString("keyboard_list", null));
        });
    }

    @Test
    public void fault9_backupWithoutInputMethodKeepsThePresentOne() throws Exception {
        withInputMethodInUse("custom", prefs -> {
            for (String preferences : new String[]{"{}", "{\"keyboard_list\":\"\"}"}) {
                String manifest = "{\"schema\":1,\"sourcePlatform\":\"android\",\"preferences\":" + preferences + "}";
                assertTrue(PreferenceBackupAdapter.restoreManifest(context, new ByteArrayInputStream(text(manifest))));
                assertEquals(preferences, "custom", prefs.getString("keyboard_list", null));
            }
        });
    }

    /** LIME before the manifest saved the settings as one Java object, and the restore clears the present ones. */
    @Test
    public void fault9_oldBackupWithoutInputMethodKeepsThePresentOne() throws Exception {
        withInputMethodInUse("custom", prefs -> {
            Map<String, ?> all = prefs.getAll();
            try {
                assertTrue(prefs.edit().putString("keyboard_state", "0;6").commit());
                java.util.HashMap<String, Object> old = new java.util.HashMap<>();
                old.put("auto_cap", true);
                File file = new File(dir, "old-settings");
                try (java.io.ObjectOutputStream output = new java.io.ObjectOutputStream(new FileOutputStream(file))) {
                    output.writeObject(old);
                }

                server.restoreDefaultSharedPreference(file);

                assertTrue(prefs.getBoolean("auto_cap", false));
                assertEquals("custom", prefs.getString("keyboard_list", null));
                assertEquals("0;6", prefs.getString("keyboard_state", null));
            } finally {
                putBack(prefs, all);
            }
        });
    }

    private interface WithPreferences {
        void run(SharedPreferences prefs) throws Exception;
    }

    private void withInputMethodInUse(String code, WithPreferences test) throws Exception {
        SharedPreferences prefs = PreferenceManager.getDefaultSharedPreferences(context);
        String before = prefs.getString("keyboard_list", null);
        try {
            assertTrue(prefs.edit().putString("keyboard_list", code).commit());
            test.run(prefs);
        } finally {
            prefs.edit().putString("keyboard_list", before).commit();
        }
    }

    @SuppressWarnings("unchecked")
    private static void putBack(SharedPreferences prefs, Map<String, ?> all) {
        SharedPreferences.Editor editor = prefs.edit().clear();
        for (Map.Entry<String, ?> entry : all.entrySet()) {
            Object value = entry.getValue();
            if (value instanceof Boolean) editor.putBoolean(entry.getKey(), (Boolean) value);
            else if (value instanceof Integer) editor.putInt(entry.getKey(), (Integer) value);
            else if (value instanceof Long) editor.putLong(entry.getKey(), (Long) value);
            else if (value instanceof Float) editor.putFloat(entry.getKey(), (Float) value);
            else if (value instanceof String) editor.putString(entry.getKey(), (String) value);
            else if (value instanceof java.util.Set) editor.putStringSet(entry.getKey(), (java.util.Set<String>) value);
        }
        editor.commit();
    }

    // ---------------------------------------------------------------- in the background, one at a time

    @Test
    public void task_secondOneIsRefusedAndTheFirstOneGoesOn() throws Exception {
        File backup = new File(dir, "backup.zip");
        controller.performBackup(Uri.fromFile(backup));
        File good = zip("good.limedb", "custom.db", goodMappingDatabase());
        CountDownLatch goOn = new CountDownLatch(1);
        AtomicBoolean onMainThread = new AtomicBoolean();
        AtomicBoolean imported = new AtomicBoolean();
        try {
            onMain(() -> controller.startImport(Uri.fromFile(good), () -> {
                onMainThread.set(Looper.myLooper() == Looper.getMainLooper());
                await(goOn);
                return "good.limedb";
            }, TABLE, false, false, () -> imported.set(true)));

            // A turned phone gives a new screen with a new controller.
            RecordingView newView = new RecordingView();
            SetupImController newScreen = new SetupImController(context, server, new SearchServer(context));
            newScreen.setSettingsView(newView);
            settle();
            assertNotNull("the new screen shows the running import", DataTask.state().getValue().progress);
            for (Runnable second : new Runnable[]{
                    () -> newScreen.startRestore(Uri.fromFile(backup)),
                    newScreen::startReset,
                    () -> newScreen.startDefaultRelatedImport(() -> fail("must be refused")),
                    () -> assertFalse(newScreen.importZippedDb(good, TABLE, false)),
                    () -> assertFalse(newScreen.restoredToDefault()),
                    () -> newScreen.importTxtTable(good, TABLE, false),
                    () -> assertNull(newScreen.copyForImport(Uri.fromFile(good), "good.limedb")),
                    () -> assertThrows(IOException.class, () -> newScreen.performRestore(Uri.fromFile(backup))),
                    () -> assertThrows(IOException.class, () -> newScreen.performBackup(Uri.fromFile(backup)))}) {
                newView.clear();
                second.run();
                settle();
                assertEquals(Collections.singletonList(context.getString(R.string.error_data_task_running)), newView.errors);
            }
            assertUserDataComplete();
        } finally {
            goOn.countDown();
            waitForTask();
        }

        assertFalse("the import must not block the screen", onMainThread.get());
        assertTrue(imported.get());
        assertTrue("the new table: " + words(), words().toString().contains("新"));
        assertNull(DataTask.state().getValue().progress);
        assertFalse("the next one can start", controller.refuseIfBusy());
    }

    @Test
    public void task_restoreInTheBackgroundGivesItsResultToThePageThatOpensLater() throws Exception {
        File backup = new File(dir, "backup.zip");
        controller.performBackup(Uri.fromFile(backup));
        datasource.clearTable(TABLE);

        onMain(() -> controller.startRestore(Uri.fromFile(backup)));
        waitForTask();

        assertEquals(context.getString(R.string.db_status_restore_ok), DataTask.takeResult());
        assertNull("only once", DataTask.takeResult());
        assertUserDataComplete();
        assertNoError();

        File noZip = file("no.zip", noise(20_000));
        onMain(() -> controller.startRestore(Uri.fromFile(noZip)));
        waitForTask();

        assertEquals(failed(R.string.error_restore_file), DataTask.takeResult());
        assertUserDataComplete();
    }

    /** With the database on hold, an import on the main thread fails at once, and another thread waits. */
    @Test
    public void task_defaultRelatedWordsAreImportedInTheBackground() {
        AtomicBoolean imported = new AtomicBoolean();
        datasource.holdDBConnection();
        try {
            onMain(() -> controller.startDefaultRelatedImport(() -> imported.set(true)));
            SystemClock.sleep(300);
            assertTrue(DataTask.isRunning());
        } finally {
            datasource.unHoldDBConnection();
            waitForTask();
        }
        assertNoError();
        assertTrue(imported.get());
        assertUserDataComplete();
    }

    /** Another app opens a file with LIME, and the user chooses the input method in a dialog. */
    @Test
    public void task_fileOfAnotherAppIsImportedInTheBackground() throws Exception {
        File good = zip("good.limedb", "custom.db", goodMappingDatabase());
        controller.setFileToImport(good);
        datasource.holdDBConnection(); // On the main thread the import would fail at once.
        try {
            onMain(() -> controller.onImportDialogImSelected(TABLE, false));
            SystemClock.sleep(300);
            assertTrue(DataTask.isRunning());
        } finally {
            datasource.unHoldDBConnection();
            waitForTask();
        }
        assertNoError();
        assertTrue("the new table: " + words(), words().toString().contains("新"));
    }

    /** The user turns the phone during an import: the new screen makes a new SearchServer on the main thread. */
    @Test
    public void task_newScreenDoesNotWaitForTheImport() throws Exception {
        CountDownLatch writing = new CountDownLatch(1);
        CountDownLatch goOn = new CountDownLatch(1);
        datasource.holdDBConnection();
        Thread writer = new Thread(() -> {
            SQLiteDatabase db = datasource.getWritableDatabase();
            db.beginTransaction();
            try {
                writing.countDown();
                goOn.await(5, TimeUnit.SECONDS);
            } catch (InterruptedException ignored) {
            } finally {
                db.endTransaction();
            }
        });
        writer.start();
        try {
            await(writing);
            long start = SystemClock.elapsedRealtime();
            onMain(() -> new SearchServer(context));
            assertTrue("the screen is frozen", SystemClock.elapsedRealtime() - start < 2_000);
            assertTrue("the database must stay on hold", datasource.isDatabaseOnHold());
        } finally {
            goOn.countDown();
            writer.join();
            datasource.unHoldDBConnection();
        }
        assertUserDataComplete();
    }

    /** During a restore the file is closed. A new screen must not open it before the new one is in place. */
    @Test
    public void task_newScreenDoesNotOpenTheFileDuringARestore() {
        datasource.holdDBConnection();
        try {
            datasource.close();
            onMain(() -> new SearchServer(context));
            assertTrue(datasource.isDatabaseOnHold());
        } finally {
            datasource.openDBConnection(true);
            datasource.unHoldDBConnection();
        }
        assertUserDataComplete();
    }

    /** The server takes the connection and never answers. */
    @Test
    public void task_downloadThatHangsCanBeCancelled() throws Exception {
        AtomicBoolean imported = new AtomicBoolean();
        try (ServerSocket silent = new ServerSocket(0)) {
            controller.downloadAndImportZippedDb(TABLE, "https://127.0.0.1:" + silent.getLocalPort() + "/x.limedb", false,
                    () -> imported.set(true));
            SystemClock.sleep(500);
            assertTrue("the download must still wait", DataTask.isRunning());

            DataTask.cancel();

            assertFalse("the next task can start at once", controller.refuseIfBusy());
        }
        SystemClock.sleep(1_000);
        settle();
        assertFalse(imported.get());
        assertNoError();
        assertUserDataComplete();
    }

    @Test(timeout = 60_000)
    public void task_downloadThatHangsEndsByItself() throws Exception {
        try (ServerSocket silent = new ServerSocket(0)) {
            assertNull(LIMEUtilities.downloadRemoteFile("https://127.0.0.1:" + silent.getLocalPort() + "/x.limedb",
                    null, context.getCacheDir(), null, null));
        }
    }

    @Test
    public void task_failedResetSaysWhy() throws Exception {
        File blocker = new File(liveFile().getPath() + ".default_tmp/x");
        assertTrue(blocker.mkdirs());
        try {
            onMain(controller::startReset);
            waitForTask();
        } finally {
            assertTrue(blocker.delete());
            assertTrue(blocker.getParentFile().delete());
        }
        assertEquals(failed(R.string.error_restore_failed), DataTask.takeResult());
        assertUserDataComplete();
    }

    private String failed(int reason) {
        return context.getString(R.string.db_status_restore_fail, context.getString(reason));
    }

    private static void onMain(Runnable work) {
        InstrumentationRegistry.getInstrumentation().runOnMainSync(work);
    }

    private static void await(CountDownLatch latch) {
        try {
            assertTrue(latch.await(20, TimeUnit.SECONDS));
        } catch (InterruptedException e) {
            throw new AssertionError(e);
        }
    }

    private void waitForTask() {
        long end = SystemClock.elapsedRealtime() + 20_000;
        while (DataTask.isRunning() && SystemClock.elapsedRealtime() < end) SystemClock.sleep(50);
        assertFalse("the task must end", DataTask.isRunning());
        settle();
    }

    // ---------------------------------------------------------------- what must be true after a refusal

    private void assertRestoreRefused(File backup) {
        view.clear();
        boolean refused = false;
        try {
            controller.performRestore(Uri.fromFile(backup));
        } catch (Exception expected) {
            refused = true;
        }
        settle();
        assertUserDataComplete();
        assertTrue(backup.getName() + ": the user must see an error", refused && !view.errors.isEmpty());
        assertNoSuccessMessage();
    }

    private void assertImportRefused(File source, String table) {
        view.clear();
        controller.importZippedDb(source, table, false);
        settle();
        assertUserDataComplete();
        assertFalse(source.getName() + ": the user must see an error", view.errors.isEmpty());
        assertNoSuccessMessage();
    }

    /**
     * Looks first at data that has nothing to do with the import. So a failure says if only the chosen
     * table is lost or all of lime.db. The log line is the proof: another inode is another file.
     */
    private void assertOtherTablesSurvive(File source, String table) throws Exception {
        try (SQLiteDatabase db = openLive()) {
            db.execSQL("insert into dayi (code, word, score) values ('zzq', '別表', 3)");
        }
        long before = Os.stat(liveFile().getPath()).st_ino;
        view.clear();
        controller.importZippedDb(source, table, false);
        settle();

        String state = "inode before=" + before
                + ", after=" + (liveFile().exists() ? Os.stat(liveFile().getPath()).st_ino : "no file")
                + ", dayi=" + rows("select word from dayi where code='zzq'")
                + ", custom=" + rows("select word from custom where code='zzq'")
                + ", related=" + rows("select cword from related where pword='萊' and cword in ('姆', '加')")
                + ", errors=" + view.errors + ", messages=" + view.messages;
        Log.i("DataSafetyTest", source.getName() + " into " + table + ": " + state);

        assertEquals("a table that was not imported is lost, so all of lime.db is lost: " + state,
                Collections.singletonList("別表"), rows("select word from dayi where code='zzq'"));
        assertUserDataComplete();
        assertFalse("the user must see an error", view.errors.isEmpty());
        assertNoSuccessMessage();
    }

    private void assertTextImportRefused(File source) {
        importText(source);
        assertUserDataComplete();
        assertFalse(source.getName() + ": the user must see an error", view.errors.isEmpty());
        assertNoSuccessMessage();
    }

    private void assertUserDataComplete() {
        assertEquals("the table of the user", Collections.singletonList("zzq|測試|7"),
                rows("select code || '|' || word || '|' || score from custom"));
        assertEquals("the name of the table", Collections.singletonList("我的輸入法"),
                rows("select desc from im where code='custom' and title='name'"));
        assertRelatedOfUserComplete();
        assertEquals("105", rows("pragma user_version").get(0));

        // The keyboard uses the same connection as the settings.
        datasource.setTableName(TABLE);
        boolean found = false;
        List<Mapping> candidates = datasource.getMappingByCode("zzq", true, false);
        if (candidates != null) for (Mapping mapping : candidates) found |= "測試".equals(mapping.getWord());
        assertTrue("the keyboard must still find the word", found);
    }

    private void assertRelatedOfUserComplete() {
        assertEquals("the related words of the user", Arrays.asList("加|0", "姆|9"),
                rows("select cword || '|' || score from related where pword='萊' and cword in ('姆', '加')"
                        + " order by cword"));
    }

    private void assertNoError() {
        settle();
        assertTrue("no error expected: " + view.errors, view.errors.isEmpty());
    }

    private void assertNoSuccessMessage() {
        String success = context.getString(R.string.setup_im_import_complete);
        assertFalse("no success message after a refusal", view.messages.contains(success));
    }

    // ---------------------------------------------------------------- a word from another app

    @Test
    public void sharedText_isAddedToTheTable() {
        share("  don't\n", R.id.btnImportCustom, "new");
        assertEquals(Arrays.asList("new|don't|1", "zzq|測試|7"), words());
        assertTrue(new SearchServer(context).hasRecord(TABLE, "new", "don't"));
    }

    /** Before, the score of 測試 became 1, so another word of the same code could come first. */
    @Test
    public void sharedText_neverLowersALearnedScore() {
        share("測試", R.id.btnImportCustom, "zzq");
        assertEquals(Collections.singletonList("zzq|測試|8"), words());
    }

    /** Any app can send any text. It must stay a text and never change another row. */
    @Test
    public void sharedText_isNeverReadAsSql() {
        String text = "x' or '1'='1";
        share(text, R.id.btnImportCustom, "zzq");
        assertEquals(new HashSet<>(Arrays.asList("zzq|" + text + "|1", "zzq|測試|7")), new HashSet<>(words()));
        assertEquals(1, datasource.getMappingByWord(text, TABLE).size());
    }

    @Test
    public void sharedText_isAddedToTheRelatedWords() {
        share("萊丙丁", R.id.btnImportRelated, null);
        assertEquals(Arrays.asList("丙丁|1|0", "加|0|0", "姆|9|0"), pairsOfTheTest());
        assertEquals(Collections.singletonList("zzq|測試|7"), words());
    }

    /** Another app shares the text, and the user picks a table, types the code and confirms. */
    private void share(String text, int button, String code) {
        try (ActivityScenario<LIMESettings> scenario = ActivityScenario.launch(LIMESettings.class)) {
            scenario.onActivity(activity -> {
                giveDatabaseTo(activity.getManageImController());
                new IntentHandler(activity, activity.getSetupImController()).processIntent(
                        new Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text));
                activity.getSupportFragmentManager().executePendingTransactions();
                View dialog = activity.getSupportFragmentManager().findFragmentByTag("ImportDialog").requireView();
                assertEquals("this is no file", View.GONE, dialog.findViewById(R.id.chkImportRestoreLearning).getVisibility());
                assertTrue(dialog.findViewById(button).isEnabled());
                assertTrue(dialog.findViewById(button).performClick());
            });
            Matcher<Root> question = withDecorView(hasDescendant(withText(R.string.dialog_confirm)));
            if (code != null) onView(isAssignableFrom(EditText.class)).inRoot(question).perform(replaceText(code));
            onView(withText(R.string.dialog_confirm)).inRoot(question).perform(click());
            settle();
            scenario.onActivity(activity ->
                    assertNull("the dialog closes only after the word is saved", activity.getSupportFragmentManager().findFragmentByTag("ImportDialog")));
        }
    }

    // ---------------------------------------------------------------- settings of another phone

    /** The page of 注音 stored 標準 without a question if it did not know the type, and changed the layout too. */
    @Test
    public void openPage_keepsThePhoneticTypeOfAnIphone() {
        SharedPreferences prefs = PreferenceManager.getDefaultSharedPreferences(context);
        String old = prefs.getString("phonetic_keyboard_type", null);
        SearchServer search = new SearchServer(context);
        ImConfig phonetic = new ImConfig();
        phonetic.setCode(LIME.DB_TABLE_PHONETIC);
        phonetic.setDesc("注音");
        try {
            assertTrue(prefs.edit().putString("phonetic_keyboard_type", "et_41").commit());
            search.setIMKeyboard(LIME.DB_TABLE_PHONETIC, "注音倚天41鍵", "phoneticet41");
            try (ActivityScenario<LIMESettings> scenario = ActivityScenario.launch(LIMESettings.class)) {
                scenario.onActivity(activity -> {
                    giveDatabaseTo(activity.getManageImController());
                    activity.getSupportFragmentManager().beginTransaction()
                            .add(android.R.id.content, ImDetailFragment.newInstance(phonetic), "phonetic").commitNow();
                });
                settle();
                SystemClock.sleep(1000); // A change of the layout has its own thread.
                scenario.onActivity(activity -> assertEquals("倚天41鍵", ((Spinner) activity.getSupportFragmentManager()
                        .findFragmentByTag("phonetic").requireView().findViewById(R.id.spinnerPhoneticType)).getSelectedItem()));
            }
            assertEquals("eten", prefs.getString("phonetic_keyboard_type", null));
            assertEquals(Collections.singletonList("phoneticet41"),
                    rows("select keyboard from im where code='phonetic' and title='keyboard'"));
        } finally {
            prefs.edit().putString("phonetic_keyboard_type", old).commit();
        }
    }

    // ---------------------------------------------------------------- pages that were open before the data changed

    /** After a restore or a reset, the number of a row on an open page can belong to another pair or word. */
    @Test
    public void openPage_changesOnlyItsOwnPair() {
        SearchServer search = new SearchServer(context);
        ManageImController page = new ManageImController(search);
        boolean[] unchanged = new boolean[1];
        page.setManageRelatedView(viewThatNotes(ManageRelatedView.class, unchanged));
        Related old = null;
        for (Related pair : search.searchRelatedForManagement("萊", 100, 0)) if ("姆".equals(pair.getCword())) old = pair;
        assertNotNull(old);
        swapNumbers(RELATED, "pword='萊' and cword='姆'", "pword='萊' and cword='加'");

        page.updateRelatedPhrase(old, "萊", "甲乙", 7);
        assertFalse(unchanged[0]);
        assertEquals(Arrays.asList("加|0|0", "甲乙|9|7"), pairsOfTheTest());

        page.updateRelatedPhrase(old, "萊", "丙丁", 8);
        assertTrue("the user must know that nothing was saved", unchanged[0]);
        unchanged[0] = false;
        page.deleteRelatedPhrase(old);
        assertTrue(unchanged[0]);
        assertEquals(Arrays.asList("加|0|0", "甲乙|9|7"), pairsOfTheTest());

        unchanged[0] = false;
        old.setCword("甲乙");
        page.deleteRelatedPhrase(old);
        assertFalse(unchanged[0]);
        assertEquals(Collections.singletonList("加|0|0"), pairsOfTheTest());
    }

    private List<String> pairsOfTheTest() {
        return rows("select cword || '|' || score || '|' || basescore from related"
                + " where pword='萊' and cword in ('姆', '加', '甲乙', '丙丁') order by cword");
    }

    @Test
    public void openPage_changesOnlyItsOwnWord() {
        // The page shows this code in lower case.
        datasource.addOrUpdateMappingRecord(TABLE, "ABC", "大寫", 3);
        SearchServer search = new SearchServer(context);
        ManageImController page = new ManageImController(search);
        boolean[] unchanged = new boolean[1];
        page.setManageImView(viewThatNotes(ManageImView.class, unchanged));
        Record old = search.getRecords(TABLE, "大寫", false, 0, 0).get(0);
        swapNumbers(TABLE, "word='大寫'", "word='測試'");

        page.updateRecord(TABLE, old, "xyz", "小寫", 4);
        assertFalse(unchanged[0]);
        assertEquals(Arrays.asList("xyz|小寫|4", "zzq|測試|7"), words());

        page.updateRecord(TABLE, old, "xyz", "別", 5);
        assertTrue("the user must know that nothing was saved", unchanged[0]);
        unchanged[0] = false;
        page.deleteRecord(TABLE, old);
        assertTrue(unchanged[0]);
        assertEquals(Arrays.asList("xyz|小寫|4", "zzq|測試|7"), words());

        unchanged[0] = false;
        page.deleteRecord(TABLE, search.getRecords(TABLE, "小寫", false, 0, 0).get(0));
        page.addRecord(TABLE, "new", "新", 1);
        assertFalse(unchanged[0]);
        assertEquals(Arrays.asList("new|新|1", "zzq|測試|7"), words());
    }

    /** The word is picked, or the pair is there twice, while the page is open. */
    @Test
    public void openPage_keepsANewScoreAndDeletesAPairThatIsThereTwice() {
        SearchServer search = new SearchServer(context);
        ManageImController page = new ManageImController(search);
        Record word = search.getRecords(TABLE, "測試", false, 0, 0).get(0);
        Related pair = new Related(), withoutFirst = new Related();
        pair.setId(rows("select _id from related where pword='萊' and cword='姆'").get(0));
        pair.setPword("萊");
        pair.setCword("姆");
        try (SQLiteDatabase db = openLive()) {
            db.execSQL("update custom set score=12 where code='zzq'");
            db.execSQL("insert into related (pword, cword, score, basescore) values ('萊', '姆', 0, 5), (null, '甲乙', 1, 0)");
        }

        page.updateRecord(TABLE, word, "zzx", "測試", word.getScore());
        assertEquals(Collections.singletonList("zzx|測試|12"), words());
        page.deleteRelatedPhrase(pair);
        assertEquals(Collections.singletonList("加|0|0"), pairsOfTheTest());

        withoutFirst.setId(rows("select _id from related where pword is null and cword='甲乙'").get(0));
        withoutFirst.setPword("");
        withoutFirst.setCword("甲乙");
        page.deleteRelatedPhrase(withoutFirst);
        assertEquals(Collections.singletonList("0"), rows("select count(*) from related where cword='甲乙'"));
    }

    /** The dialog for a word of another app shows a success only for true. */
    @Test
    public void add_saysIfNothingWasSaved() {
        ManageImController page = new ManageImController(new SearchServer(context));
        datasource.holdDBConnection();
        try {
            assertFalse(page.addRecord(TABLE, "new", "新", 1));
            assertFalse(page.addRelatedPhrase("萊", "丙丁", 1));
        } finally {
            datasource.unHoldDBConnection();
        }
        assertUserDataComplete();
        assertTrue(page.addRecord(TABLE, "new", "新", 1));
        assertTrue(page.addRelatedPhrase("萊", "丙丁", 1));
        assertTrue("the pair is there already", page.addRelatedPhrase("萊", "丙丁", 1));
    }

    /** The word was looked up without its code, so an old row with the same word looked like the new one. */
    @Test
    public void add_saysIfOnlyAnotherCodeHasTheWord() {
        try (SQLiteDatabase db = openLive()) {
            db.execSQL("create trigger refuse before insert on custom begin select raise(abort, 'refused'); end");
        }
        assertFalse(new ManageImController(new SearchServer(context)).addRecord(TABLE, "new", "測試", 1));
        assertUserDataComplete();
    }

    /** After a turn of the phone Android makes the page and the sheet again. The entry of the user must not be lost. */
    @Test
    public void openSheet_savesTheEntryAfterATurnOfThePhone() {
        datasource.addOrUpdateMappingRecord(TABLE, "ABC", "大寫", 3);
        SearchServer search = new SearchServer(context);
        ManageImEditSheet editWord = ManageImEditSheet.newInstance();
        ManageImFragment page = ManageImFragment.newInstance(1, TABLE);
        editWord.setFragment(page, search.getRecords(TABLE, "大寫", false, 0, 0).get(0));
        saveAfterATurn(page, editWord, true, R.id.edt_word, "轉");
        assertEquals(Arrays.asList("ABC|轉|3", "zzq|測試|7"), words());

        ManageImAddSheet addWord = ManageImAddSheet.newInstance();
        page = ManageImFragment.newInstance(1, TABLE);
        addWord.setFragment(page);
        saveAfterATurn(page, addWord, false, R.id.edt_code, "new", R.id.edt_word, "新");
        assertEquals(Arrays.asList("ABC|轉|3", "new|新|0", "zzq|測試|7"), words());

        ManageRelatedEditSheet editPair = ManageRelatedEditSheet.newInstance();
        ManageRelatedFragment pairs = ManageRelatedFragment.newInstance(1);
        Related pair = null;
        for (Related related : search.searchRelatedForManagement("萊", 100, 0)) if ("姆".equals(related.getCword())) pair = related;
        editPair.setFragment(pairs, pair);
        saveAfterATurn(pairs, editPair, true, R.id.edt_related, "甲乙");
        ManageRelatedAddSheet addPair = ManageRelatedAddSheet.newInstance();
        pairs = ManageRelatedFragment.newInstance(1);
        addPair.setFragment(pairs);
        saveAfterATurn(pairs, addPair, false, R.id.edt_word, "萊", R.id.edt_related, "丙丁");
        assertEquals(Arrays.asList("丙丁|0|0", "加|0|0", "甲乙|9|0"), pairsOfTheTest());
    }

    private void saveAfterATurn(Fragment page, DialogFragment sheet, boolean asks, Object... fieldsAndTexts) {
        try (ActivityScenario<LIMESettings> scenario = ActivityScenario.launch(LIMESettings.class)) {
            scenario.onActivity(activity -> {
                FragmentManager fragments = activity.getSupportFragmentManager();
                fragments.beginTransaction().add(android.R.id.content, page).commitNow();
                sheet.show(fragments, "sheet");
                fragments.executePendingTransactions();
                for (int i = 0; i < fieldsAndTexts.length; i += 2) {
                    ((TextView) sheet.requireDialog().findViewById((int) fieldsAndTexts[i])).setText((String) fieldsAndTexts[i + 1]);
                }
            });
            scenario.recreate();
            scenario.onActivity(activity -> {
                DialogFragment again = (DialogFragment) activity.getSupportFragmentManager().findFragmentByTag("sheet");
                assertNotNull(again);
                assertNotSame(sheet, again);
            });
            waitForFocusOfTheSheet(scenario);
            scenario.onActivity(activity -> {
                DialogFragment again = (DialogFragment) activity.getSupportFragmentManager().findFragmentByTag("sheet");
                giveDatabaseTo(activity.getManageImController());
                assertTrue(again.requireDialog().findViewById(R.id.btn_save).performClick());
            });
            // The sheet is a window too, so name the window of the question.
            if (asks) onView(withText(R.string.dialog_confirm)).inRoot(withDecorView(hasDescendant(withText(R.string.dialog_confirm)))).perform(click());
            InstrumentationRegistry.getInstrumentation().waitForIdleSync();
        }
    }

    /** Without the focus nobody can use the sheet. Espresso would only say that its window has no focus, not which one has it. */
    private static void waitForFocusOfTheSheet(ActivityScenario<LIMESettings> scenario) {
        AtomicBoolean focus = new AtomicBoolean();
        long end = SystemClock.elapsedRealtime() + 10_000;
        while (true) {
            scenario.onActivity(activity -> {
                DialogFragment sheet = (DialogFragment) activity.getSupportFragmentManager().findFragmentByTag("sheet");
                focus.set(sheet.requireDialog().getWindow().getDecorView().hasWindowFocus());
            });
            if (focus.get()) return;
            if (SystemClock.elapsedRealtime() > end) fail("the sheet has no focus after the turn, but: " + windowsWithFocus());
            SystemClock.sleep(50);
        }
    }

    private static String windowsWithFocus() {
        StringBuilder found = new StringBuilder();
        try (InputStream windows = new ParcelFileDescriptor.AutoCloseInputStream(
                InstrumentationRegistry.getInstrumentation().getUiAutomation().executeShellCommand("dumpsys window"))) {
            for (String line : new String(readAll(windows), StandardCharsets.UTF_8).split("\n")) {
                if (line.contains("mCurrentFocus")) found.append(line.trim()).append(' ');
            }
        } catch (IOException e) {
            found.append(e);
        }
        return found.toString();
    }

    /** The settings have no database while a test runs. See LIMESettings.isRunningInTestMode. */
    private void giveDatabaseTo(ManageImController controller) {
        try {
            java.lang.reflect.Field server = ManageImController.class.getDeclaredField("searchServer");
            server.setAccessible(true);
            server.set(controller, new SearchServer(context));
        } catch (ReflectiveOperationException e) {
            throw new AssertionError(e);
        }
    }

    private static <T> T viewThatNotes(Class<T> type, boolean[] unchanged) {
        return type.cast(Proxy.newProxyInstance(type.getClassLoader(), new Class<?>[] {type}, (view, method, arguments) -> {
            if (method.getName().equals("onUnchanged")) unchanged[0] = true;
            return null;
        }));
    }

    /** As in a restored database: both rows are there, with other numbers. */
    private void swapNumbers(String table, String one, String other) {
        String first = rows("select _id from " + table + " where " + one).get(0);
        String second = rows("select _id from " + table + " where " + other).get(0);
        try (SQLiteDatabase db = openLive()) {
            db.execSQL("update " + table + " set _id=-1 where _id=" + first);
            db.execSQL("update " + table + " set _id=" + first + " where _id=" + second);
            db.execSQL("update " + table + " set _id=" + second + " where _id=-1");
        }
    }

    // ---------------------------------------------------------------- export

    @Test
    public void export_oneAfterTheOtherIsComplete() throws Exception {
        for (String table : new String[] {RELATED, RELATED, TABLE, TABLE, RELATED}) {
            File target = new File(dir, "export.limedb");
            File export = table.equals(TABLE) ? controller.exportZippedDb(table, target, null)
                    : controller.exportZippedDbRelated(target, null);
            assertNotNull(table, export);
            assertEquals(rows("select count(*) from " + table), rows(unzipSingle(export), "select count(*) from " + table));
        }
        assertNoError();
        assertUserDataComplete();
    }

    /** An empty file would look like a good one until the user needs it. */
    @Test
    public void export_thatFailsLeavesNoFileAndSaysSo() throws Exception {
        File target = new File(dir, "export.limedb");
        datasource.holdDBConnection();
        try {
            assertExportFailed(controller.exportZippedDbRelated(target, null), target);
            assertExportFailed(controller.exportTxtTableRelated(target, null), target);
        } finally {
            datasource.unHoldDBConnection();
        }
        assertUserDataComplete();

        // The words are copied, and then the names of the input method cannot be read.
        try (SQLiteDatabase db = openLive()) {
            db.execSQL("alter table im rename to im_away");
        }
        // Not opened again: LIME would set a database without this table aside.
        assertExportFailed(controller.exportZippedDb(TABLE, target, null), target);
        try (SQLiteDatabase db = openLive()) {
            db.execSQL("drop table if exists im");
            db.execSQL("alter table im_away rename to im");
            db.execSQL("delete from custom");
        }
        datasource.openDBConnection(true);
        assertExportFailed(controller.exportZippedDb(TABLE, target, null), target);
        assertExportFailed(controller.exportTxtTable(TABLE, target, null), target);
    }

    private void assertExportFailed(File export, File target) {
        settle();
        assertNull(export);
        assertFalse("no file that looks like a good one", target.exists());
        assertEquals("one message", Collections.singletonList(context.getString(R.string.error_export_table)), view.errors);
        view.clear();
    }

    // ---------------------------------------------------------------- helpers

    private void importRelated(byte[] database) throws IOException {
        controller.importZippedDb(zip("related.limedb", "related.db", database), RELATED, false);
        settle();
    }

    /** The text import works in its own thread, and the end shows as hidden progress. */
    private void importText(File source) {
        importText(source, false);
    }

    private void importText(File source, boolean keepLearned) {
        settle(); // An import before this one may still hide its progress.
        view.clear();
        controller.importTxtTable(source, TABLE, keepLearned);
        long end = SystemClock.elapsedRealtime() + 20_000;
        while (view.hidden == 0 && SystemClock.elapsedRealtime() < end) SystemClock.sleep(50);
        assertTrue("the text import must end", view.hidden > 0);
        SystemClock.sleep(300);
        settle();
    }

    private void settle() {
        InstrumentationRegistry.getInstrumentation().waitForIdleSync();
    }

    private byte[] goodMappingDatabase() {
        return readQuietly(database("good" + SystemClock.elapsedRealtimeNanos() + ".db", 105,
                "create table custom " + MAPPING_COLUMNS,
                "create table im " + IM_COLUMNS,
                "insert into custom (code, word, score, basescore) values ('abc', '新', 0, 1)",
                "insert into im (code, title, desc) values ('custom', 'name', '新表')"));
    }

    private byte[] relatedDatabase(String scoreColumns, String... inserts) {
        List<String> sql = new ArrayList<>();
        sql.add("create table related (_id integer primary key autoincrement, pword text, cword text, "
                + scoreColumns + ")");
        sql.addAll(Arrays.asList(inserts));
        return readQuietly(database("related" + SystemClock.elapsedRealtimeNanos() + ".db", 105,
                sql.toArray(new String[0])));
    }

    private File database(String name, int version, String... statements) {
        File file = new File(dir, name);
        try (SQLiteDatabase db = SQLiteDatabase.openOrCreateDatabase(file, null)) {
            // Android adds a journal beside the file; one plain file is what a user has.
            for (String sql : statements) db.execSQL(sql);
            db.setVersion(version);
        }
        return file;
    }

    private byte[] defaultDatabase() throws IOException {
        try (InputStream input = context.getResources().openRawResource(R.raw.lime)) {
            return readAll(input);
        }
    }

    private static void replaceLive(Context context, LimeDB datasource, byte[] content) throws IOException {
        datasource.holdDBConnection();
        datasource.close();
        File live = context.getDatabasePath(LIME.DATABASE_NAME);
        for (String suffix : new String[]{"", "-journal", "-wal", "-shm"}) {
            File file = new File(live.getPath() + suffix);
            if (file.exists()) assertTrue(file.delete());
        }
        if (content != null) write(live, content);
        datasource.unHoldDBConnection();
        assertTrue(datasource.openDBConnection(true));
        datasource.ensureCurrentDatabase();
    }

    private File liveFile() {
        return context.getDatabasePath(LIME.DATABASE_NAME);
    }

    private SQLiteDatabase openLive() {
        return SQLiteDatabase.openDatabase(liveFile().getPath(), null,
                SQLiteDatabase.OPEN_READWRITE | SQLiteDatabase.NO_LOCALIZED_COLLATORS, damaged -> { });
    }

    /** Reads the file itself, so a lost lime.db cannot hide behind an open connection. */
    private List<String> rows(String sql) {
        return rows(liveFile(), sql);
    }

    private static List<String> rows(File file, String sql) {
        List<String> result = new ArrayList<>();
        if (!file.exists()) return Collections.singletonList("no file " + file.getName());
        // The empty handler keeps this test from deleting a damaged file itself.
        try (SQLiteDatabase db = SQLiteDatabase.openDatabase(file.getPath(), null,
                SQLiteDatabase.OPEN_READONLY | SQLiteDatabase.NO_LOCALIZED_COLLATORS, damaged -> { });
             Cursor cursor = db.rawQuery(sql, null)) {
            while (cursor.moveToNext()) result.add(cursor.getString(0));
        }
        return result;
    }

    private File unzipSingle(File zip) throws IOException {
        try (ZipFile input = new ZipFile(zip)) {
            assertEquals(1, input.size());
            try (InputStream entry = input.getInputStream(input.entries().nextElement())) {
                return file("unzipped" + SystemClock.elapsedRealtimeNanos() + ".db", readAll(entry));
            }
        }
    }

    private File file(String name, byte[] content) throws IOException {
        File file = new File(dir, name);
        write(file, content);
        return file;
    }

    private File zip(String name, String entry, byte[] content) throws IOException {
        File file = new File(dir, name);
        try (ZipOutputStream out = new ZipOutputStream(new FileOutputStream(file))) {
            addEntry(out, entry, content);
        }
        return file;
    }

    /** Stored without compression, so that a changed byte is a wrong checksum and nothing else. */
    private static void addEntry(ZipOutputStream out, String name, byte[] content) throws IOException {
        CRC32 crc = new CRC32();
        crc.update(content);
        ZipEntry entry = new ZipEntry(name);
        entry.setMethod(ZipEntry.STORED);
        entry.setSize(content.length);
        entry.setCompressedSize(content.length);
        entry.setCrc(crc.getValue());
        out.putNextEntry(entry);
        out.write(content);
        out.closeEntry();
    }

    private static void flipByteInFirstEntry(File zip, String entry, int offset) throws IOException {
        byte[] bytes = readFile(zip);
        int position = 30 + entry.getBytes(StandardCharsets.UTF_8).length + offset;
        bytes[position] ^= 0x55;
        write(zip, bytes);
    }

    private static byte[] noise(int size) {
        byte[] bytes = new byte[size];
        new java.util.Random(1).nextBytes(bytes);
        return bytes;
    }

    private static byte[] text(String value) {
        return value.getBytes(StandardCharsets.UTF_8);
    }

    private static byte[] readQuietly(File file) {
        try {
            return readFile(file);
        } catch (IOException e) {
            throw new AssertionError(e);
        }
    }

    private static byte[] readFile(File file) throws IOException {
        try (InputStream input = new FileInputStream(file)) {
            return readAll(input);
        }
    }

    private static byte[] readAll(InputStream input) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] buffer = new byte[64 * 1024];
        int count;
        while ((count = input.read(buffer)) != -1) out.write(buffer, 0, count);
        return out.toByteArray();
    }

    private static void write(File file, byte[] content) throws IOException {
        try (FileOutputStream out = new FileOutputStream(file)) {
            out.write(content);
        }
    }

    /** Keeps what the user would see. */
    private static class RecordingView implements LIMESettingsView {
        final List<String> errors = Collections.synchronizedList(new ArrayList<>());
        final List<String> messages = Collections.synchronizedList(new ArrayList<>());
        volatile int hidden;

        void clear() {
            errors.clear();
            messages.clear();
            hidden = 0;
        }

        @Override public void onError(String message) { errors.add(message); }
        @Override public void showToast(String message, int duration) { messages.add(message); }
        @Override public void onProgress(int percentage, String status) { messages.add(status); }
        @Override public void showProgress(String message) { }
        @Override public synchronized void hideProgress() { hidden++; }
        @Override public void navigateToFragment(int position) { }
        @Override public void finishActivity() { }
    }
}

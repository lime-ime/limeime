package org.limeime;

import static androidx.test.espresso.Espresso.onView;
import static androidx.test.espresso.action.ViewActions.click;
import static androidx.test.espresso.action.ViewActions.scrollTo;
import static androidx.test.espresso.assertion.ViewAssertions.doesNotExist;
import static androidx.test.espresso.matcher.ViewMatchers.isDisplayed;
import static androidx.test.espresso.matcher.ViewMatchers.withId;
import static org.hamcrest.Matchers.allOf;
import static org.junit.Assert.*;

import android.content.Context;
import android.content.SharedPreferences;
import android.database.Cursor;
import android.os.SystemClock;
import android.util.Log;
import android.view.View;

import androidx.preference.PreferenceManager;
import androidx.test.core.app.ActivityScenario;
import androidx.test.espresso.NoMatchingViewException;
import androidx.test.espresso.PerformException;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.hamcrest.Matcher;
import org.junit.After;
import org.junit.AfterClass;
import org.junit.Before;
import org.junit.BeforeClass;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.limeime.data.ImConfig;
import org.limeime.data.Mapping;
import org.limeime.limedb.FirstStart;
import org.limeime.limedb.LimeDB;
import org.limeime.limedb.SharedTables;
import org.limeime.limedb.SuppliedDatabase;
import org.limeime.ui.controller.ManageImController;
import org.limeime.ui.controller.SetupImController;
import org.limeime.ui.LIMESettings;
import org.limeime.ui.view.ImDetailFragment;
import org.limeime.ui.view.ImInstallFragment;
import org.sqlite.database.sqlite.SQLiteDatabase;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.lang.reflect.Field;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.zip.ZipInputStream;

/** The update of an installed table of 注音, 倉頡 or 行列 to the common one. All files are the real ones of the folder Database. */
@RunWith(AndroidJUnit4.class)
public class TableUpdateTest {
    private static File savedDatabase;

    private final Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
    private final List<File> files = new ArrayList<>();
    private SharedPreferences settings;
    private LimeDB datasource;
    private DBServer dbServer;
    private SearchServer server;

    @BeforeClass
    public static void saveDatabase() throws Exception {
        Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        DBServer.getInstance(context).datasource.whileClosed(live -> savedDatabase = LdSearchTest.saveLive(live));
    }

    @AfterClass
    public static void putDatabaseBack() throws Exception {
        LdSearchTest.putLiveBack(savedDatabase);
    }

    @Before
    public void setUp() throws Exception {
        dbServer = DBServer.getInstance(context);
        datasource = dbServer.datasource;
        settings = PreferenceManager.getDefaultSharedPreferences(context);
        File model = file("table-model.db");
        try (SQLiteDatabase db = SQLiteDatabase.openOrCreateDatabase(model, null)) {
            LdSearchTest.addModel(db);
            db.setVersion(105);
        }
        SuppliedDatabase.setForTesting(model);
        FirstStart.enabled = true;
        LdSearchTest.replaceLive(LdSearchTest.read(Lime6Seed.open()));
        server = new SearchServer(context);
    }

    @After
    public void tearDown() throws Exception {
        settings.edit().remove("restore_on_import_cj").remove("phonetic_keyboard_type").commit();
        datasource.whileClosed(live -> { });
        SuppliedDatabase.setForTesting(null);
        FirstStart.enabled = BuildConfig.LIME7;
        for (File file : files) assertTrue(!file.exists() || file.delete());
    }

    /** Issue 443: the download of 行列 and 注音 brings the other tables, and a table of the user stays. */
    @Test(timeout = 600000)
    public void theDownloadBringsTheOtherInputTables() throws Exception {
        dbServer.importZippedDb(asset("lime7-array.limedb"), "array", false);
        dbServer.importZippedDb(asset("lime7-phonetic.limedb"), "phonetic", false);
        assertEquals("9300", live("SELECT count(*) FROM array_shortcode").get(0));
        assertEquals("394", live("SELECT count(*) FROM array_special").get(0));
        assertEquals("60368", live("SELECT count(*) FROM array_phrase").get(0));
        assertEquals("1141", live("SELECT count(*) FROM phonetic_symbol").get(0));
        assertEquals("4", live("SELECT count(*) FROM im WHERE title='version' AND code IN ('array_shortcode','array_special','array_phrase','phonetic_symbol')").get(0));
        live("DELETE FROM array_special");
        live("INSERT INTO array_special(code,position,word) VALUES('zz',1,'甲')");
        live("DELETE FROM im WHERE code='array_special'");
        dbServer.importZippedDb(asset("lime7-array.limedb"), "array", false);
        assertEquals("1", live("SELECT count(*) FROM array_special").get(0));
    }

    @Test(timeout = 600000)
    public void theUpdateOf倉頡KeepsWhatBelongsToTheUser() throws Exception {
        settings.edit().putBoolean("restore_on_import_cj", false).commit(); // The hidden switch of the page has no effect.
        update("cj.limedb", "cj", 119087, 1143, SharedTables.OLDER);
    }

    @Test(timeout = 600000)
    public void theUpdateOfTheOldFileOf倉頡KeepsWhatBelongsToTheUser() throws Exception {
        update("cj.zip", "cj", 119087, 1143, SharedTables.OLDER);
    }

    @Test(timeout = 600000)
    public void theUpdateOf注音KeepsWhatBelongsToTheUser() throws Exception {
        update("phoneticcomplete.zip", "phonetic", 97925, 0, SharedTables.OLDER_WITH_PHRASES);
    }

    @Test(timeout = 600000)
    public void theUpdateOf行列KeepsWhatBelongsToTheUser() throws Exception {
        update("array.zip", "array", 32851, 0, SharedTables.OLDER);
    }

    private void update(String old, String table, int count, int low, int notice) throws Exception {
        dbServer.importZippedDb(asset(old), table, false);
        File fresh = unzipped("lime7-" + table + ".limedb");
        List<String> supplied = rows(fresh, "SELECT code||'|'||word FROM " + table + " ORDER BY _id");
        assertEquals(count, supplied.size());
        Set<String> suppliedSet = new HashSet<>(supplied);

        // The user adds one row without a pick, edits a supplied one, and changes the settings.
        ManageImController page = new ManageImController(server);
        assertTrue(page.addRecord(table, "zzzz", "甲乙", 0));
        String edited = null, gone = null;
        for (String row : live("SELECT code||'|'||word FROM " + table + " WHERE code<>'' AND length(word)=1 ORDER BY _id DESC LIMIT 20000")) {
            if (edited == null && suppliedSet.contains(row)) edited = row;
            if (gone == null && !suppliedSet.contains(row) && !row.contains("zzzz")) gone = row;
        }
        assertNotNull(edited);
        assertNotNull("an old row that the new table does not have", gone);
        String code = edited.substring(0, edited.lastIndexOf('|')), word = edited.substring(code.length() + 1);
        for (org.limeime.data.Record one : server.getRecords(table, word, false, 0, 0)) {
            if (code.equals(one.getCodeorig())) {
                page.updateRecord(table, one, code, "丙丁");
                break;
            }
        }
        write("DELETE FROM im WHERE code='" + table + "' AND title='keyboard'",
                "INSERT INTO im(code,title,desc,keyboard) VALUES('" + table + "','keyboard','my keyboard','limenum')",
                "INSERT INTO im(code,title,desc) VALUES('" + table + "','disable','true')");
        dbServer.setImConfig(table, "name", "我的字根");
        dbServer.setImConfig(table, "limeendkey", ";");
        write("UPDATE im SET disable='true' WHERE code='" + table + "' AND title='name'");
        assertTrue(dbServer.runFirstStart());

        // One pick that is not the first of its list, and one of a row that the new table does not have
        datasource.setTableName(table);
        server.setTableName(table, true, true);
        String keys = live("SELECT o.code FROM " + table + " AS o WHERE length(o.code)=3 AND length(o.word)=1 GROUP BY o.code HAVING count(*) BETWEEN 3 AND 9"
                + " ORDER BY o.code LIMIT 40").stream().filter(one -> supplied.stream().filter(row -> row.startsWith(one + "|")).count() > 2).findFirst().get();
        List<Mapping> list = exact(keys);
        Mapping second = list.stream().skip(1).filter(one -> suppliedSet.contains(keys + "|" + one.getWord())).findFirst().get();
        for (int i = 0; i < 9; i++) pick(second);
        assertEquals(second.getWord(), exact(keys).get(0).getWord());
        String goneCode = gone.substring(0, gone.lastIndexOf('|')), goneWord = gone.substring(goneCode.length() + 1);
        pick(exact(goneCode).stream().filter(one -> one.getWord().equals(goneWord)).findFirst().get());
        List<String> learning = live("SELECT context||'|'||word||'|'||userscore FROM ngram WHERE userscore>0 ORDER BY 1");
        assertTrue(learning.toString(), learning.contains("@#" + table + "/" + keys + "|" + second.getWord() + "|9"));
        assertTrue(learning.toString(), learning.stream().anyMatch(one -> one.startsWith("@#" + table + "/") && one.contains("|" + goneWord + "|")));

        assertEquals(notice, server.updateOf(table));
        long start = SystemClock.elapsedRealtime();
        tap(table, asset("lime7-" + table + ".limedb"));
        Log.i("TableUpdate", old + ": " + (SystemClock.elapsedRealtime() - start) + " ms");
        assertEquals(SharedTables.NONE, server.updateOf(table));

        // All rows of the new table in their order, and then only those of the user
        List<String> all = live("SELECT code||'|'||word FROM " + table + " ORDER BY _id");
        assertEquals(supplied, all.subList(0, count));
        Set<String> extra = new HashSet<>(all.subList(count, all.size()));
        assertEquals(new HashSet<>(Arrays.asList("zzzz|甲乙", code + "|丙丁", gone)), extra);
        assertEquals(count + 3, all.size());
        assertEquals(Collections.singletonList("" + low), live("SELECT count(*) FROM " + table + " WHERE basescore=-1"));
        assertEquals(rows(fresh, "SELECT basescore FROM " + table + " ORDER BY _id"), live("SELECT basescore FROM " + table + " ORDER BY _id LIMIT " + count));
        assertEquals("the helper table stays out", Collections.emptyList(), live("SELECT name FROM sqlite_master WHERE name='old_rows'"));

        assertEquals(Collections.singletonList("my keyboard|limenum"), live("SELECT desc||'|'||keyboard FROM im WHERE code='" + table + "' AND title='keyboard'"));
        assertEquals(Collections.singletonList("我的字根|true"), live("SELECT desc||'|'||disable FROM im WHERE code='" + table + "' AND title='name'"));
        assertEquals(Collections.singletonList(";"), live("SELECT desc FROM im WHERE code='" + table + "' AND title='limeendkey'"));
        assertEquals("the switch of the iPhone", Collections.singletonList("true"), live("SELECT desc FROM im WHERE code='" + table + "' AND title='disable'"));

        assertTrue(dbServer.runFirstStart());
        assertEquals("no use counts again", learning, live("SELECT context||'|'||word||'|'||userscore FROM ngram WHERE userscore>0 ORDER BY 1"));
        assertEquals("the picked word is still first", second.getWord(), exact(keys).get(0).getWord());

        // The same file again: nothing gets lost, and nothing comes twice.
        tap(table, asset("lime7-" + table + ".limedb"));
        assertEquals(new HashSet<>(all), new HashSet<>(live("SELECT code||'|'||word FROM " + table)));
        assertEquals(Collections.singletonList("" + all.size()), live("SELECT count(*) FROM " + table));
    }

    /** The settings that the user did not change come from the new file. */
    @Test(timeout = 600000)
    public void anUpdateWithoutChangesOfTheUserIsTheNewTable() throws Exception {
        dbServer.importZippedDb(asset("array.zip"), "array", false);
        tap("array", asset("lime7-array.limedb"));
        assertEquals(Collections.singletonList("32851"), live("SELECT count(*) FROM array"));
        String info = "SELECT title||'|'||ifnull(desc,'')||'|'||ifnull(keyboard,'')||'|'||ifnull(disable,'') FROM im WHERE code='array' ORDER BY title";
        assertEquals(rows(unzipped("lime7-array.limedb"), info), live(info));
    }

    /** The list and the page of the input method, each with a real touch on 更新. The row must not take the touch. */
    @Test(timeout = 600000)
    public void aTapOnTheButtonUpdatesTheTable() throws Exception {
        File fresh = asset("lime7-cj.limedb");
        for (boolean isList : new boolean[]{true, false}) {
            dbServer.importZippedDb(asset("cj.limedb"), "cj", false);
            assertEquals(SharedTables.OLDER, server.updateOf("cj"));
            CountDownLatch done = new CountDownLatch(1);
            List<String> urls = Collections.synchronizedList(new ArrayList<>());
            try (ActivityScenario<LIMESettings> scenario = ActivityScenario.launch(LIMESettings.class)) {
                scenario.onActivity(activity -> {
                    // During tests, the application makes its pages without a search server.
                    setController(activity, "manageImController", new ManageImController(server));
                    setController(activity, "setupImController", new SetupImController(activity, dbServer, server) {
                        @Override
                        public void downloadAndImportZippedDb(String tableName, String url, boolean restoreLearning, Runnable onSuccess) {
                            urls.add(tableName + " " + restoreLearning + " " + url.replaceFirst(".*/Database/", ""));
                            new Thread(() -> {
                                dbServer.importZippedDb(fresh, tableName, restoreLearning);
                                activity.runOnUiThread(() -> {
                                    onSuccess.run();
                                    done.countDown();
                                });
                            }).start();
                        }
                    });
                    ImConfig im = new ImConfig();
                    im.setCode("cj");
                    im.setDesc("倉頡");
                    activity.getSupportFragmentManager().beginTransaction()
                            .replace(android.R.id.content, isList ? ImInstallFragment.newInstance() : ImDetailFragment.newInstance(im)).commitNow();
                });
                Matcher<View> button = allOf(withId(R.id.btn_update), isDisplayed());
                for (int i = 0; ; i++) { // The page reads the table in another thread.
                    try {
                        if (!isList && i == 0) onView(withId(R.id.btn_update)).perform(scrollTo());
                        onView(button).perform(click());
                        break;
                    } catch (NoMatchingViewException | PerformException e) {
                        if (i == 40) throw e;
                        SystemClock.sleep(250);
                    }
                }
                assertTrue("the touch came to the button", done.await(5, TimeUnit.MINUTES));
                assertEquals(Collections.singletonList("cj true lime7/cj.limedb"), urls);
                assertEquals(SharedTables.NONE, server.updateOf("cj"));
                for (int i = 0; i < 40; i++) { // The notice is gone.
                    try {
                        onView(button).check(doesNotExist());
                        break;
                    } catch (AssertionError e) {
                        if (i == 39) throw e;
                        SystemClock.sleep(250);
                    }
                }
            }
        }
    }

    /** LIME 7 does not remove 關聯字庫. The other tables keep their button. */
    @Test
    public void onlyThePageOfTheRelatedWordsHasNoRemoveButton() {
        try (ActivityScenario<LIMESettings> scenario = ActivityScenario.launch(LIMESettings.class)) {
            scenario.onActivity(activity -> {
                for (String code : new String[]{"related", "cj"}) {
                    ImConfig im = new ImConfig();
                    im.setCode(code);
                    ImDetailFragment page = ImDetailFragment.newInstance(im);
                    activity.getSupportFragmentManager().beginTransaction().replace(android.R.id.content, page).commitNow();
                    assertEquals(code, code.equals("related") ? View.GONE : View.VISIBLE,
                            page.requireView().findViewById(R.id.btn_remove_im).getVisibility());
                }
            });
        }
    }

    private static void setController(LIMESettings activity, String name, Object controller) {
        try {
            Field field = LIMESettings.class.getDeclaredField(name);
            field.setAccessible(true);
            field.set(activity, controller);
        } catch (ReflectiveOperationException e) {
            throw new AssertionError(e);
        }
    }

    @Test(timeout = 600000)
    public void aDamagedDownloadChangesNothing() throws Exception {
        for (String[] one : new String[][]{{"cj.limedb", "cj"}, {"phoneticcomplete.zip", "phonetic"}}) {
            dbServer.importZippedDb(asset(one[0]), one[1], false);
            assertTrue(dbServer.runFirstStart());
            datasource.setTableName(one[1]);
            server.setTableName(one[1], true, true);
            String keys = live("SELECT code FROM " + one[1] + " WHERE length(code)=3 AND length(word)=1 GROUP BY code HAVING count(*)>2 LIMIT 1").get(0);
            pick(exact(keys).get(1));
            String[] queries = {"SELECT code||'|'||word||'|'||ifnull(score,'')||'|'||ifnull(basescore,'') FROM " + one[1] + " ORDER BY _id",
                    "SELECT context||'|'||word||'|'||userscore FROM ngram ORDER BY 1", "SELECT title||'|'||ifnull(desc,'') FROM im ORDER BY _id"};
            List<List<String>> before = new ArrayList<>();
            for (String query : queries) before.add(live(query));

            byte[] good = LdSearchTest.read(new FileInputStream(asset("lime7-" + one[1] + ".limedb")));
            byte[] changed = good.clone();
            for (int i = good.length / 2; i < good.length / 2 + 2000; i++) changed[i] ^= 0x55;
            for (byte[] damaged : new byte[][]{Arrays.copyOf(good, good.length / 2), changed}) {
                File file = file("damaged.limedb");
                write(damaged, file);
                assertThrows(RuntimeException.class, () -> tap(one[1], file));
                for (int i = 0; i < queries.length; i++) assertEquals(before.get(i), live(queries[i]));
            }
            assertNotEquals(SharedTables.NONE, server.updateOf(one[1]));
        }
    }

    // Helpers

    /** The button 更新, with a local file in place of the download */
    private void tap(String table, File file) {
        new SetupImController(context, dbServer, server) {
            @Override
            public void downloadAndImportZippedDb(String tableName, String url, boolean restoreLearning, Runnable onSuccess) {
                dbServer.importZippedDb(file, tableName, restoreLearning);
            }
        }.updateTable(table, "", null);
    }

    /** The rows for exactly these keys, in the order of the list */
    private List<Mapping> exact(String keys) {
        List<Mapping> all = datasource.searchLd(keys, true, true, true, datasource.newLdSearch(keys)), list = new ArrayList<>();
        assertNotNull(keys, all);
        for (Mapping one : all) {
            org.limeime.core.LimeLd.Found found = one.getFound();
            if (found != null && (found.sources & org.limeime.core.LimeLd.TABLE) != 0 && found.keys == keys.length()
                    && (found.flags & (org.limeime.core.LimeLd.UNFINISHED | org.limeime.core.LimeLd.OTHER_TONE)) == 0) list.add(one);
        }
        return list;
    }

    private void pick(Mapping word) throws Exception {
        String uses = "SELECT ifnull(sum(userscore),0) FROM ngram WHERE context LIKE '@#%'";
        List<String> before = live(uses);
        server.commit(word, true, false, () -> { });
        server.learnRelatedPhraseAndUpdateScore(word);
        server.postFinishInput();
        for (int i = 0; i < 200 && live(uses).equals(before); i++) SystemClock.sleep(25);
        assertNotEquals(word.getWord(), before, live(uses));
    }

    private static List<String> live(String query) {
        return rows(LdSearchTest.live(), query);
    }

    private static List<String> rows(File file, String query) {
        List<String> rows = new ArrayList<>();
        try (SQLiteDatabase db = SQLiteDatabase.openDatabase(file.getPath(), null, SQLiteDatabase.OPEN_READWRITE | SQLiteDatabase.WAL_WITH_ONE_CONNECTION);
             Cursor cursor = db.rawQuery(query, null)) {
            while (cursor.moveToNext()) rows.add(cursor.getString(0));
        }
        return rows;
    }

    private void write(String... commands) throws Exception {
        datasource.whileClosed(live -> {
            try (SQLiteDatabase db = SQLiteDatabase.openDatabase(live.getPath(), null, SQLiteDatabase.OPEN_READWRITE)) {
                for (String command : commands) db.execSQL(command);
            }
        });
    }

    private File file(String name) {
        File file = new File(context.getCacheDir(), name);
        assertTrue(!file.exists() || file.delete());
        files.add(file);
        return file;
    }

    private File asset(String name) throws Exception {
        File file = file(name);
        write(LdSearchTest.read(InstrumentationRegistry.getInstrumentation().getContext().getAssets().open(name)), file);
        return file;
    }

    private File unzipped(String name) throws Exception {
        File file = file(name + ".db");
        try (ZipInputStream zip = new ZipInputStream(InstrumentationRegistry.getInstrumentation().getContext().getAssets().open(name))) {
            assertNotNull(zip.getNextEntry());
            write(LdSearchTest.read(zip), file);
        }
        return file;
    }

    private static void write(byte[] content, File file) throws Exception {
        try (FileOutputStream output = new FileOutputStream(file)) {
            output.write(content);
        }
    }
}

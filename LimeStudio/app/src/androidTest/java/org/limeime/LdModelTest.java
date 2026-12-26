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
import static org.junit.Assert.assertTrue;
import static org.junit.Assume.assumeTrue;

import android.content.Context;
import android.content.SharedPreferences;
import android.database.Cursor;
import org.sqlite.database.sqlite.SQLiteDatabase;
import android.os.SystemClock;
import android.util.Log;

import androidx.preference.PreferenceManager;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.After;
import org.junit.AfterClass;
import org.junit.Before;
import org.junit.BeforeClass;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.limeime.data.Mapping;
import org.limeime.global.LIME;
import org.limeime.limedb.LimeDB;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * LIME 7 with the real language model, as the user gets it. It runs only in a build with {@code -Plime7Model} (LIME7.md). LdModelTest.swift is the same for iOS. The files for some tests come with adb. Without
 * them, their tests are skipped.
 */
@RunWith(AndroidJUnit4.class)
public class LdModelTest {
    /** phonetic.db: a table phonetic. user-6138.db: the lime.db of a user of LIME 6.1.38. */
    private static final File PRIVATE = new File("/data/local/tmp/lime7");
    private static final String TAG = "LdModelTest";

    private static File saved;
    private Context context;
    private DBServer server;
    private LimeDB datasource;
    private SharedPreferences settings;

    @BeforeClass
    public static void saveDatabase() throws Exception {
        if (!BuildConfig.LIME7) return;
        Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        saved = new File(context.getCacheDir(), "ld-model-saved.db");
        DBServer.getInstance(context).datasource.whileClosed(live -> copy(new FileInputStream(live), saved));
    }

    @AfterClass
    public static void putDatabaseBack() throws Exception {
        if (!BuildConfig.LIME7) return;
        replaceLive(new FileInputStream(saved), null);
        assertTrue(saved.delete());
    }

    @Before
    public void setUp() throws Exception {
        assumeTrue("only for a build with the language model", BuildConfig.LIME7);
        context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        server = DBServer.getInstance(context);
        datasource = server.datasource;
        server.prepareModel();
        settings = PreferenceManager.getDefaultSharedPreferences(context);
        settings.edit().remove("phonetic_keyboard_type").remove("physical_keyboard_type").remove("learning_switch")
                .putString("similiar_list", "20").commit();
    }

    @After
    public void tearDown() {
        if (settings != null) settings.edit().remove("similiar_list").remove("smart_chinese_input").commit();
    }

    /** The examples of LIME 6 with the search of lime-core. A case with the field {@code core} has another result there. */
    @Test(timeout = 900000)
    public void theExamplesWithTheRealModel() throws Exception {
        List<String> wrong = new ArrayList<>();
        int count = 0;
        for (String data : new String[]{"complete", "standard", "small"}) {
            boolean isClean = false;
            for (JSONObject example : LdExamples.examples()) {
                if (!example.getString("data").equals(data)) continue;
                JSONArray rows = example.optJSONArray("rows");
                if (!isClean || rows != null) install(data, example, rows);
                isClean = rows == null;
                JSONObject core = example.optJSONObject("core");
                if (core != null) example.put("steps", core.getJSONArray("steps"));
                settings.edit().putBoolean("smart_chinese_input", example.getBoolean("smart")).commit();
                SearchServer search = phonetic();
                for (boolean all : example.getBoolean("smart") ? new boolean[]{false} : new boolean[]{false, true}) {
                    LdExamples.runSteps(example, all, wrong, (input, before) -> {
                        List<Mapping> list = type(search, input, before);
                        return all ? LdExamples.completeList(search, input) : list;
                    });
                }
                count++;
            }
        }
        for (String one : wrong) Log.w(TAG, one);
        assertTrue("only " + count + " examples", count > 40);
        assertTrue(wrong.size() + ": " + wrong, wrong.isEmpty());
    }

    /** As in LIME 6: of several tones in a row the last one counts, and a pick takes them all. */
    @Test(timeout = 240000)
    public void theLastToneCounts() throws Exception {
        install("complete", null, null);
        SearchServer search = phonetic();
        for (String[] input : new String[][]{{"cl63", "cl3"}, {"cl33", "cl3"}, {"cl36", "cl6"}, {"2k37", "2k7"}, {"su3cl63", "su3cl3"}}) {
            List<Mapping> twice = type(search, input[0], ""), once = type(search, input[1], "");
            assertEquals(input[0], once.get(0).getWord(), twice.get(0).getWord());
            assertEquals(input[0], input[0].length(), search.getRealCodeLength(twice.get(0), input[0]));
        }
    }

    /**
     * The two characters of each code have the same score, and the less common one is the first row. A single character stays in the order
     * of the table, as in LIME 6 and DIME. In a phrase, the model decides.
     */
    @Test(timeout = 240000)
    public void theModelDecidesBetweenEqualRowsOfAPhrase() throws Exception {
        File table = new File(PRIVATE, "phonetic.db");
        assumeTrue("no " + table, table.canRead());
        install(new FileInputStream(table), null);
        List<String> wrong = new ArrayList<>();
        for (boolean build : new boolean[]{true, false}) {
            settings.edit().putBoolean("smart_chinese_input", build).commit();
            SearchServer search = phonetic();
            for (String[] pair : new String[][]{{"g4", "市"}, {"w8", "它"}, {"yji4", "做"}, {"fu4", "企"}, {"ap6", "門"},
                    {"ej/ yji4", "工作"}, {"wu0 fu4", "天氣"}, {"204g4", "但是"}, {"ru.4g4", "就是"}, {"ji3ap6", "我們"}, {"w8 ap6", "他們"},
                    {"ej/yji", "工作"}, {"wu0fu", "天氣"}, {"20g", "但是"}, {"ru.g", "就是"}, {"jiap", "我們"}, {"w8ap", "他們"}}) {
                List<String> words = LdExamples.words(type(search, pair[0], ""));
                Log.i(TAG, pair[0] + " " + build + ": " + words.subList(0, Math.min(8, words.size())));
                if (!pair[1].equals(words.get(0))) wrong.add(pair[0] + " gives " + words.get(0) + ", expected " + pair[1]);
            }
        }
        assertTrue(wrong.size() + ": " + wrong, wrong.isEmpty());
    }

    /**
     * Each input method without tones gives the rows of LIME 6 in the order of LIME 6 (scripts/input_method_cases.txt). The row of the
     * full code is first. The phrases of lime-core can be between them.
     */
    @Test(timeout = 900000)
    public void eachInputMethodKeepsTheOrderOfLime6() throws Exception {
        replaceLive(context.getResources().openRawResource(R.raw.lime), null);
        List<String[]> cases = new ArrayList<>();
        Map<String, String> files = new LinkedHashMap<>();
        try (BufferedReader lines = new BufferedReader(new InputStreamReader(InstrumentationRegistry.getInstrumentation().getContext()
                .getAssets().open("input_method_cases.txt"), StandardCharsets.UTF_8))) {
            for (String line; (line = lines.readLine()) != null; ) {
                if (line.isEmpty() || line.startsWith("#")) continue;
                cases.add(line.split("\t"));
                files.put(line.split("\t")[1], line.split("\t")[0]);
            }
        }
        assertEquals(12, files.size());
        for (Map.Entry<String, String> one : files.entrySet()) {
            File file = new File(context.getCacheDir(), "ld-model-table.zip");
            copy(InstrumentationRegistry.getInstrumentation().getContext().getAssets().open(one.getValue()), file);
            server.importZippedDb(file, one.getKey());
            assertTrue(file.delete());
        }
        assertTrue(server.runFirstStart());
        List<String> wrong = new ArrayList<>();
        SearchServer search = new SearchServer(context);
        for (String[] one : cases) {
            search.setTableName(one[1], true, true);
            List<String> expected = Arrays.asList(one).subList(3, one.length);
            List<Mapping> list = search.getMappingByCode(one[2], true, false);
            List<String> words = LdExamples.words(list.subList(1, list.size()));
            boolean isCode = datasource.countRecords(one[1], "code = ?", new String[]{one[2]}) > 0;
            List<String> rows = new ArrayList<>(words);
            rows.retainAll(expected);
            if (!rows.equals(expected) || isCode && !words.get(0).equals(expected.get(0))) {
                wrong.add(one[1] + " " + one[2] + ": " + words.subList(0, Math.min(12, words.size())) + ", LIME 6: " + expected);
            }
        }
        for (String one : wrong) Log.w(TAG, one);
        assertTrue(wrong.size() + ": " + wrong, wrong.isEmpty());
    }

    /** 你好 with the keys of each 注音 keyboard, with its tones and without them. With 許氏 and 倚天 26 keys the user sees the reading. */
    @Test(timeout = 240000)
    public void eachPhoneticKeyboardFindsThePhrase() throws Exception {
        install("standard", null, null);
        try {
            for (String[] one : new String[][]{{"standard", "su3cl3", "sucl"}, {"et_41", "ne3hz3", "nehz"},
                    {"hsu", "nefhwf", "nehw"}, {"eten26", "nejhzj", "nehz"}}) {
                settings.edit().putString("phonetic_keyboard_type", one[0]).commit();
                SearchServer search = phonetic();
                for (int i = 1; i < 3; i++) {
                    Mapping first = type(search, one[i], "").get(0);
                    assertEquals(one[0] + " " + one[i], "你好", first.getWord());
                    assertEquals(one[0] + " " + one[i], i == 1 ? "su3cl3" : "sucl", first.getCode());
                    assertEquals(one[0] + " " + one[i], one[i].length(), search.getRealCodeLength(first, one[i]));
                }
            }
        } finally {
            settings.edit().remove("phonetic_keyboard_type").commit();
        }
    }

    /** ， and 。 for their own keys, as in LIME 6. */
    @Test(timeout = 240000)
    public void aCommaGivesTheFullWidthOne() throws Exception {
        install("standard", null, null);
        SearchServer search = new SearchServer(context);
        search.setTableName(LIME.DB_TABLE_CUSTOM, true, true);
        for (String[] one : new String[][]{{",", "，"}, {".", "。"}}) {
            List<Mapping> list = search.getMappingByCode(one[0], true, false);
            assertEquals(Arrays.asList(one), LdExamples.words(list));
            assertEquals(1, LIMEService.defaultHighlightedCandidateIndex(list, false));
        }
        assertTrue(LdExamples.words(type(phonetic(), ",", "")).contains("，"));
    }

    /** The rule of LIME 6 for 工做. The words can be others here, but not the rule. */
    @Test(timeout = 240000)
    public void theListDoesNotDependOnEarlierKeys() throws Exception {
        install("standard", null, null);
        SearchServer search = phonetic();
        for (String[] input : new String[][]{{"ej/ ", "yji4"}, {"ej/ ", "rm4"}, {"u ", "m04"}, {"g/ ", "up "}, {"g4", "ru04"}, {"g4", "g6"}}) {
            String keys = input[0] + input[1];
            List<String> typed = LdExamples.words(type(search, keys, ""));
            Log.i(TAG, keys + ": " + typed.subList(0, Math.min(8, typed.size())));
            for (String[] searches : new String[][]{{input[0], keys}, {keys}}) {
                search.initialCache();
                List<Mapping> rows = null;
                for (String one : searches) rows = search.getMappingByCode(one, true, false);
                assertEquals(keys + " with " + searches.length + " searches", typed, LdExamples.words(rows.subList(1, rows.size())));
            }
        }
    }

    /** Nothing that the user taught LIME 6 is gone after the first start, and the tables are still complete for LIME 6. */
    @Test(timeout = 240000)
    public void aRealDatabaseOfLime6KeepsAllLearning() throws Exception {
        File user = new File(PRIVATE, "user-6138.db");
        assumeTrue("no " + user, user.canRead());
        File dictionary = dictionary("phoneticcomplete.zip");
        List<String> before = new ArrayList<>();
        replaceLive(new FileInputStream(user), db -> {
            fillPhonetic(db, dictionary);
            db.execSQL("UPDATE phonetic SET score=1+_id%7 WHERE _id%500=0");
            db.execSQL("UPDATE related SET score=1+_id%5 WHERE _id%900=0 AND cword<>''");
            before.addAll(learned(db));
        });
        assertTrue(dictionary.delete());
        assertTrue("only " + before.size(), before.size() > 200);
        long start = SystemClock.elapsedRealtime();
        assertTrue(server.runFirstStart());
        Log.i(TAG, "The first start took " + (SystemClock.elapsedRealtime() - start) + " ms");
        assertFalse(server.needsFirstStart());

        List<String> tables = new ArrayList<>(), missing = new ArrayList<>(before);
        datasource.whileClosed(live -> {
            try (SQLiteDatabase db = SQLiteDatabase.openDatabase(live.getPath(), null, SQLiteDatabase.OPEN_READWRITE)) {
                assertEquals(105, db.getVersion());
                tables.addAll(learned(db));
                assertEquals("the supplied pairs are in the model", Collections.singletonList("1"), rows(db, "SELECT count(*)<1000 FROM related"));
                missing.clear();
                missing.addAll(rows(db, "SELECT word FROM phonetic WHERE score>0 AND length(word) BETWEEN 2 AND 4"
                        + " AND NOT EXISTS(SELECT 1 FROM ngram n WHERE n.context='' AND n.word=phonetic.word AND n.userscore>=phonetic.score)"));
                missing.addAll(rows(db, "SELECT pword||cword FROM related WHERE score>0 AND cword<>''"
                        + " AND NOT EXISTS(SELECT 1 FROM ngram n WHERE n.context=pword AND n.word=cword AND n.userscore>=related.score)"));
            }
        });
        List<String> lost = new ArrayList<>(before);
        lost.removeAll(tables);
        assertTrue("not in the tables: " + lost.size(), lost.isEmpty());
        for (String word : missing) Log.w(TAG, "not in ngram: " + word);
        assertTrue("not in ngram: " + missing.size(), missing.isEmpty());
        assertFalse(type(phonetic(), "su3cl3", "").isEmpty());
    }

    // Helpers

    private interface Change { void run(SQLiteDatabase db) throws IOException; }

    private static List<String> learned(SQLiteDatabase db) {
        List<String> rows = rows(db, "SELECT pword||'|'||cword||'|'||score FROM related WHERE score>0 AND cword<>''");
        for (String table : rows(db, "SELECT m.name FROM sqlite_master m WHERE type='table' AND name NOT IN('related','dictionary')"
                + " AND sql LIKE '%code3r%' AND sql LIKE '%score%'")) {
            rows.addAll(rows(db, "SELECT '" + table + "|'||code||'|'||word||'|'||score FROM [" + table + "] WHERE score>0"));
        }
        return rows;
    }

    private static List<String> rows(SQLiteDatabase db, String sql) {
        List<String> rows = new ArrayList<>();
        try (Cursor cursor = db.rawQuery(sql, null)) {
            while (cursor.moveToNext()) rows.add(cursor.getString(0));
        }
        return rows;
    }

    /** As the keyboard does, and each list must be from lime-core. */
    private static List<Mapping> type(SearchServer search, String input, String before) throws Exception {
        List<Mapping> rows = LdExamples.typeKeys(search, input, before);
        boolean isFromCore = false;
        for (Mapping row : rows) isFromCore |= row.getFound() != null;
        assertTrue("the present search answers " + input, isFromCore);
        return rows;
    }

    private SearchServer phonetic() {
        SearchServer search = new SearchServer(context);
        search.setTableName(LIME.DB_TABLE_PHONETIC, true, true);
        search.initialCache();
        return search;
    }

    private File dictionary(String zip) throws Exception {
        File file = new File(context.getCacheDir(), "ld-model-table.db");
        LdExamples.unzipDictionary(zip, file);
        return file;
    }

    private void install(String data, JSONObject example, JSONArray changed) throws Exception {
        if (data.equals("small")) {
            JSONArray rows = example.getJSONObject("table").getJSONArray("rows");
            replaceLive(context.getResources().openRawResource(R.raw.lime), db -> {
                for (int i = 0; i < rows.length(); i++) {
                    JSONArray row = rows.optJSONArray(i);
                    String code = row.optString(0);
                    db.execSQL("INSERT INTO phonetic(code,code3r,word,score,basescore) VALUES(?,?,?,?,?)", new Object[]{
                            code, code.charAt(0) + code.substring(1).replaceAll("[3467 ]", ""), row.optString(1), row.optInt(2), row.optInt(3)});
                }
            });
            assertTrue(server.runFirstStart());
            return;
        }
        File table = dictionary(data.equals("complete") ? "phoneticcomplete.zip" : "phonetic.zip");
        install(new FileInputStream(table), changed);
        assertTrue(table.delete());
    }

    private void install(InputStream table, JSONArray changed) throws Exception {
        File file = new File(context.getCacheDir(), "ld-model-source.db");
        copy(table, file);
        replaceLive(context.getResources().openRawResource(R.raw.lime), db -> {
            fillPhonetic(db, file);
            for (int i = 0; changed != null && i < changed.length(); i++) {
                JSONArray row = changed.optJSONArray(i);
                db.execSQL("UPDATE phonetic SET score=?,basescore=? WHERE code=? AND word=?",
                        new Object[]{row.optInt(2), row.optInt(3), row.optString(0), row.optString(1)});
            }
        });
        assertTrue(file.delete());
        assertTrue(server.runFirstStart());
    }

    private static void fillPhonetic(SQLiteDatabase db, File table) {
        db.execSQL("ATTACH DATABASE '" + table.getPath() + "' AS source");
        db.execSQL("DELETE FROM main.phonetic");
        db.execSQL("INSERT INTO main.phonetic(code,code3r,word,score,basescore)"
                + " SELECT code,code3r,word,coalesce(score,0),coalesce(basescore,0) FROM source.phonetic ORDER BY _id");
        db.execSQL("DETACH DATABASE source");
    }

    /** The next first start does all of its work. */
    private static void replaceLive(InputStream content, Change change) throws IOException {
        Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB datasource = DBServer.getInstance(context).datasource;
        datasource.whileClosed(live -> {
            for (String suffix : new String[]{"", "-journal", "-wal", "-shm"}) {
                File old = new File(live.getPath() + suffix);
                if (old.exists()) assertTrue(old.delete());
            }
            copy(content, live);
            if (change == null) return;
            try (SQLiteDatabase db = SQLiteDatabase.openDatabase(live.getPath(), null, SQLiteDatabase.OPEN_READWRITE)) {
                change.run(db);
            }
        });
        datasource.ensureCurrentDatabase();
        SearchServer.resetCache(true);
    }

    private static void copy(InputStream content, File target) throws IOException {
        try (InputStream input = content; FileOutputStream output = new FileOutputStream(target)) {
            byte[] buffer = new byte[65536];
            for (int count; (count = input.read(buffer)) != -1; ) output.write(buffer, 0, count);
        }
    }
}

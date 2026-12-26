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
import android.content.SharedPreferences;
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
import org.limeime.core.LimeLd;
import org.limeime.data.Mapping;
import org.limeime.limedb.FirstStart;
import org.limeime.limedb.LimeDB;
import org.limeime.limedb.SuppliedDatabase;
import org.sqlite.database.sqlite.SQLiteDatabase;

import java.io.File;
import java.io.FileInputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;

/**
 * The lists of the input tables have the same order as in LIME 6 after the same picks. LIME 6 itself gave the order in order_as_lime6.json, and its part
 * "about" explains the steps. OrderAsLime6Test.swift reads the same file for iOS.
 */
@RunWith(AndroidJUnit4.class)
public class OrderAsLime6Test {
    private static final String[] SWITCHES = {"learning_switch", "physical_keyboard_sort", "learn_phrase"};
    private static byte[] savedDatabase;

    private final Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
    private final List<String> problems = new ArrayList<>();
    private SharedPreferences settings;
    private LimeDB datasource;
    private SearchServer server;
    private String table;
    private File model;

    @BeforeClass
    public static void saveDatabase() throws Exception {
        Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        DBServer.getInstance(context).datasource.whileClosed(live -> savedDatabase = live.exists() ? LdSearchTest.read(new FileInputStream(live)) : null);
    }

    @AfterClass
    public static void putDatabaseBack() throws Exception {
        LdSearchTest.replaceLive(savedDatabase);
    }

    @Before
    public void setUp() throws Exception {
        datasource = DBServer.getInstance(context).datasource;
        settings = PreferenceManager.getDefaultSharedPreferences(context);
        model = new File(context.getCacheDir(), "order-model.db");
        assertTrue(!model.exists() || model.delete());
        try (SQLiteDatabase db = SQLiteDatabase.openOrCreateDatabase(model, null)) {
            LdSearchTest.addModel(db);
            db.execSQL("INSERT INTO ngram(context,word,basescore) VALUES('','乙',-1),('','己',-1)"); // for the built phrase
            db.setVersion(105);
        }
        SuppliedDatabase.setForTesting(model);
        FirstStart.enabled = true;
    }

    @After
    public void tearDown() throws Exception {
        resetSwitches();
        datasource.whileClosed(live -> { });
        SuppliedDatabase.setForTesting(null);
        FirstStart.enabled = BuildConfig.LIME7;
        assertTrue(model.delete());
    }

    private void resetSwitches() {
        SharedPreferences.Editor editor = settings.edit().remove("phonetic_keyboard_type").remove("physical_keyboard_type");
        for (String name : SWITCHES) editor.remove(name);
        editor.commit();
    }

    @Test(timeout = 600000)
    public void eachListHasTheOrderOfLime6() throws Exception {
        JSONObject data = new JSONObject(new String(LdSearchTest.read(getClass().getResourceAsStream("/order_as_lime6.json")), StandardCharsets.UTF_8));
        JSONArray cases = data.getJSONArray("cases");
        assertTrue(cases.length() >= 24);
        List<String> failed = new ArrayList<>();
        for (int i = 0; i < cases.length(); i++) {
            JSONObject one = cases.getJSONObject(i);
            String name = one.getString("name");
            problems.clear();
            table = one.getString("table");
            prepare(data.getJSONObject("rows").getJSONArray(table));
            run(name, one.getJSONArray("steps"), one.getJSONArray("android"));
            Log.i("OrderAsLime6", name + ": " + (problems.isEmpty() ? "as LIME 6" : String.join("\n", problems)));
            failed.addAll(problems);
        }
        assertEquals(String.join("\n", failed), 0, failed.size());
    }

    /** The scores of LIME 6 become counts at the first start. */
    private void prepare(JSONArray rows) throws Exception {
        resetSwitches();
        LdSearchTest.replaceLive(LdSearchTest.read(context.getResources().openRawResource(R.raw.lime)));
        try (SQLiteDatabase db = SQLiteDatabase.openDatabase(LdSearchTest.live().getPath(), null, SQLiteDatabase.OPEN_READWRITE)) {
            db.execSQL("DELETE FROM " + table);
            for (int i = 0; i < rows.length(); i++) {
                JSONArray row = rows.getJSONArray(i);
                db.execSQL("INSERT INTO " + table + "(code,code3r,word,score,basescore) VALUES(?,?,?,?,?)", new Object[]{row.getString(0),
                        row.getString(0).replaceAll("[3467 ]", ""), row.getString(1), row.getInt(2), row.isNull(3) ? null : row.getInt(3)});
            }
        }
        DBServer server = DBServer.getInstance(context);
        assertTrue(server.runFirstStart());
        datasource.setTableName(table);
        this.server = new SearchServer(context);
        this.server.setTableName(table, true, true);
    }

    private void run(String name, JSONArray steps, JSONArray expected) throws Exception {
        List<String> built = new ArrayList<>();
        int list = 0;
        for (int i = 0; i < steps.length(); i++) {
            JSONObject step = steps.getJSONObject(i);
            switch (step.getString("do")) {
                case "pick":
                    boolean screen = !step.getString("how").equals("physical");
                    for (int n = step.getInt("times"); n > 0; n--) take(name, find(step.getString("keys"), step.getString("word"), screen), step.getString("code"));
                    break;
                case "built": {
                    JSONArray parts = step.getJSONArray("parts"), start = parts.getJSONArray(0), all = parts.getJSONArray(parts.length() - 1);
                    Mapping phrase = find(all.getString(0), all.getString(1), true);
                    assertTrue(name, (phrase.getFound().sources & LimeLd.BUILT) != 0);
                    built.add(phrase.getWord());
                    int before = count(start.getString(0), start.getString(1));
                    finish(phrase);
                    waitForCount(name, start.getString(0), start.getString(1), before);
                    break;
                }
                case "switch":
                    settings.edit().putBoolean(step.getString("name"), step.getBoolean("on")).commit();
                    break;
                case "none":
                    takeWithoutARow(step);
                    break;
                case "list": {
                    List<String> want = new ArrayList<>();
                    JSONArray words = expected.getJSONArray(list++);
                    for (int n = 0; n < words.length(); n++) if (!built.contains(words.getString(n))) want.add(words.getString(n));
                    List<String> found = list(step.getString("keys"), !step.getString("keyboard").equals("physical"));
                    if (!want.equals(found)) problems.add(name + ", " + step.getString("keys") + ": LIME 6 " + want + ", LIME 7 " + found);
                    break;
                }
                default:
                    fail(step.toString());
            }
        }
        assertEquals(name, expected.length(), list);
    }

    private List<Mapping> search(String keys, boolean screen) {
        List<Mapping> list = datasource.searchLd(keys, screen, true, true, datasource.newLdSearch(keys));
        assertNotNull(keys, list);
        return list;
    }

    private List<String> list(String keys, boolean screen) {
        List<String> words = new ArrayList<>();
        for (Mapping one : search(keys, screen)) {
            LimeLd.Found found = one.getFound();
            if (found == null || (found.sources & LimeLd.TABLE) == 0) continue;
            // 注音 has only the rows for exactly these keys here. The order of the other results is the one of 連打.
            boolean exact = found.keys == keys.length() && (found.flags & (LimeLd.UNFINISHED | LimeLd.OTHER_TONE)) == 0;
            if (exact || !table.equals("phonetic")) words.add(one.getWord());
        }
        return words;
    }

    private Mapping find(String keys, String word, boolean screen) {
        for (Mapping one : search(keys, screen)) if (one.getWord().equals(word)) return one;
        throw new AssertionError(keys + " has no " + word);
    }

    /** As the keyboard, for an input with one pick */
    private void finish(Mapping picked) throws Exception {
        server.commit(picked, true, false, () -> { });
        server.learnRelatedPhraseAndUpdateScore(picked);
        server.postFinishInput();
    }

    private void take(String name, Mapping picked, String code) throws Exception {
        int before = count(code, picked.getWord());
        finish(picked);
        waitForCount(name, code, picked.getWord(), before);
    }

    /** The learning has its own threads. */
    private void waitForCount(String name, String code, String word, int before) {
        long end = SystemClock.elapsedRealtime() + 5000;
        while (count(code, word) == before && SystemClock.elapsedRealtime() < end) SystemClock.sleep(20);
        if (count(code, word) != before + 1) problems.add(name + ": " + code + " " + word + " has the count " + count(code, word) + " after " + before);
    }

    private int count(String code, String word) {
        try (SQLiteDatabase db = SQLiteDatabase.openDatabase(LdSearchTest.live().getPath(), null, SQLiteDatabase.OPEN_READWRITE | SQLiteDatabase.WAL_WITH_ONE_CONNECTION);
             android.database.Cursor row = db.rawQuery("SELECT userscore FROM ngram WHERE context=? AND word=?", new String[]{"@#" + table + "/" + code, word})) {
            return row.moveToFirst() ? row.getInt(0) : 0;
        }
    }

    private void takeWithoutARow(JSONObject step) throws Exception {
        Mapping picked = new Mapping();
        picked.setWord(step.getString("word"));
        picked.setCode(step.getString("keys"));
        switch (step.getString("what")) {
            case "related":
                picked.setPword("甲");
                picked.setRelatedPhraseRecord();
                break;
            case "typed":
                picked.setComposingCodeRecord();
                break;
            case "emoji":
                picked.setEmojiRecord();
                break;
            default:
                return; // LIMEService does not call the learning if keys stay.
        }
        server.learnRelatedPhraseAndUpdateScore(picked);
        SystemClock.sleep(500);
    }
}

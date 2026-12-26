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

import androidx.preference.PreferenceManager;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.limeime.data.Mapping;
import org.limeime.data.Record;
import org.limeime.limedb.LimeDB;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * A text table without scores keeps the order of its rows (#91), with 啟動選取排序 on, as it is by default.
 * LimeDBTest.swift uses the same files.
 */
@RunWith(AndroidJUnit4.class)
public class ImportOrderTest {
    private static final String TRICODE = "3code_v.20260816.2_utf8-corrected.cin";

    private final Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
    private final List<File> files = new ArrayList<>();
    private LimeDB limeDB;
    private boolean oldSort;

    @Before
    public void setUp() {
        oldSort = PreferenceManager.getDefaultSharedPreferences(context).getBoolean("learning_switch", true);
        setSort(true);
        limeDB = new LimeDB(context);
        assertTrue(limeDB.openDBConnection(false));
    }

    @After
    public void tearDown() {
        setSort(oldSort);
        limeDB.clearTable("custom");
        for (File file : files) file.delete();
    }

    @Test
    public void importWithoutScoresKeepsTheOrderOfTheFile() throws Exception {
        for (String type : new String[]{"cin", "lime"}) {
            importText(asset("import_order." + type), type.equals("cin") ? 30 : 19);
            checkOrder(type, "import");
        }
    }

    @Test
    public void exportAndImportKeepTheOrderOfTheFile() throws Exception {
        for (String type : new String[]{"cin", "lime"}) {
            int rows = type.equals("cin") ? 30 : 19;
            importText(asset("import_order." + type), rows);
            List<String> scores = scores();
            File exported = file("import_order_export.lime");
            assertTrue(limeDB.exportTxtTable("custom", exported, null));
            importText(exported, rows);
            checkOrder(type, "export and import");
            assertEquals(scores, scores());
        }
    }

    @Test
    public void scoresInTheFileStay() throws Exception {
        importText(asset("import_order.lime"), 19);
        List<String> scores = scores();
        for (String row : new String[]{"ga 火 0 5", "ga 土 0 9", "ga 金 0 5", "gz 你 0 0", "gz 人 0 0", "mix 你 0 50",
                "high 你 0 700", "zero 你 0 0", "gp 我們 0 9"}) {
            assertTrue(row + " in " + scores, scores.contains(row));
        }
        // The first row of a code has the score of its word, but a rare one gets 2, so smart input can use the code.
        assertTrue(scores.toString(), scores.contains("three 你 0 " + limeDB.getBaseScore("你")));
        assertTrue(limeDB.getBaseScore("ㄅ") < 2);
        importText(asset("import_order.cin"), 30);
        assertTrue(scores().contains("no ㄅ 0 2"));
    }

    /** A complete table that people use. Its author sorted it. */
    @Test
    public void everyCodeOfARealTableKeepsItsOrder() throws Exception {
        File table = asset(TRICODE);
        Map<String, Set<String>> expected = new LinkedHashMap<>();
        int rows = 0;
        boolean inside = false;
        for (String line : lines(TRICODE)) {
            line = line.trim();
            if (line.startsWith("%chardef")) inside = line.endsWith("begin");
            else if (inside && !line.isEmpty() && !line.startsWith("#")) {
                String[] row = line.split("[ \\t]+");
                expected.computeIfAbsent(row[0].toLowerCase(java.util.Locale.US), k -> new LinkedHashSet<>()).add(row[1]);
                rows++;
            }
        }
        importText(table, rows);
        int several = 0;
        List<String> wrong = new ArrayList<>();
        for (Map.Entry<String, Set<String>> code : expected.entrySet()) {
            if (code.getValue().size() < 2) continue;
            several++;
            String order = String.join("", code.getValue());
            String found = exactWords(code.getKey());
            if (!order.equals(found)) wrong.add(code.getKey() + " " + order + " -> " + found);
        }
        assertTrue(several > 5000);
        assertEquals("codes in another order: " + wrong.size(), "[]", wrong.subList(0, Math.min(5, wrong.size())).toString());
    }

    private void checkOrder(String type, String step) throws IOException {
        int count = 0;
        for (String line : lines("import_order_expected.txt")) {
            String[] part = line.split("\\|");
            if (!part[0].equals(type)) continue;
            assertEquals(step + ", " + type + ", " + part[1], part[2], exactWords(part[1]));
            count++;
        }
        assertTrue(count >= 8);
    }

    private String exactWords(String code) {
        // A file can have a word two times. The search shows it once.
        Set<String> words = new java.util.LinkedHashSet<>();
        List<Mapping> rows = TableRows.of(limeDB, code);
        // As the search: the uses, then the supplied score, then the place in the file
        rows.sort(java.util.Comparator.comparingInt(Mapping::getScore).thenComparingInt(Mapping::getBasescore).reversed());
        for (Mapping m : rows) words.add(m.getWord());
        return String.join("", words);
    }

    private List<String> scores() {
        List<String> rows = new ArrayList<>();
        for (Record r : limeDB.getRecordList("custom", null, false, 0, 0)) {
            rows.add(r.getCode() + " " + r.getWord() + " " + r.getScore() + " " + r.getBasescore());
        }
        java.util.Collections.sort(rows);
        return rows;
    }

    private void importText(File source, int rows) throws Exception {
        limeDB.clearTable("custom");
        limeDB.setTableName("custom");
        limeDB.setFilename(source);
        limeDB.importTxtTable("custom", null);
        java.lang.reflect.Field field = LimeDB.class.getDeclaredField("importThread");
        field.setAccessible(true);
        Thread thread = (Thread) field.get(limeDB);
        if (thread != null) thread.join(120000);
        assertEquals(rows, limeDB.countRecords("custom", null, null));
    }

    private void setSort(boolean on) {
        PreferenceManager.getDefaultSharedPreferences(context).edit().putBoolean("learning_switch", on).commit();
    }

    private InputStream open(String name) throws IOException {
        return InstrumentationRegistry.getInstrumentation().getContext().getAssets().open(name);
    }

    private List<String> lines(String name) throws IOException {
        List<String> lines = new ArrayList<>();
        try (BufferedReader reader = new BufferedReader(new InputStreamReader(open(name), StandardCharsets.UTF_8))) {
            for (String line; (line = reader.readLine()) != null; ) if (!line.startsWith("# ")) lines.add(line);
        }
        return lines;
    }

    private File file(String name) {
        File file = new File(context.getCacheDir(), name);
        files.add(file);
        return file;
    }

    private File asset(String name) throws IOException {
        File file = file(name);
        try (InputStream in = open(name); FileOutputStream out = new FileOutputStream(file)) {
            byte[] buffer = new byte[8192];
            for (int n; (n = in.read(buffer)) > 0; ) out.write(buffer, 0, n);
        }
        return file;
    }
}

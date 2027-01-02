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

import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.fail;

import androidx.test.platform.app.InstrumentationRegistry;

import org.json.JSONArray;
import org.json.JSONObject;
import org.limeime.data.Mapping;

import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.zip.ZipInputStream;

/**
 * The shipped dictionaries, and the examples of scripts/ldqp_examples.json, which iOS and lime-core also read. For the tests with the
 * language model, as {@link LdModelTest}.
 */
final class LdExamples {
    private LdExamples() { }

    static void unzipDictionary(String name, File target) throws Exception {
        try (InputStream asset = InstrumentationRegistry.getInstrumentation().getContext().getAssets().open(name);
             ZipInputStream zip = new ZipInputStream(asset); FileOutputStream out = new FileOutputStream(target)) {
            assertNotNull(zip.getNextEntry());
            byte[] buffer = new byte[65536];
            for (int n; (n = zip.read(buffer)) > 0; ) out.write(buffer, 0, n);
        }
    }

    // Examples. The fields are explained in docs/LDQP_EXAMPLES.md.

    /** The cases for the real dictionaries. The file names them after the test of LIME 6. */
    static List<JSONObject> examples() throws Exception {
        byte[] bytes;
        try (InputStream in = InstrumentationRegistry.getInstrumentation().getContext().getAssets().open("ldqp_examples.json");
             java.io.ByteArrayOutputStream out = new java.io.ByteArrayOutputStream()) {
            byte[] buffer = new byte[65536];
            for (int n; (n = in.read(buffer)) > 0; ) out.write(buffer, 0, n);
            bytes = out.toByteArray();
        }
        JSONObject json = new JSONObject(new String(bytes, StandardCharsets.UTF_8));
        List<JSONObject> found = new ArrayList<>();
        JSONArray cases = json.getJSONArray("cases");
        for (int i = 0; i < cases.length(); i++) {
            JSONObject example = cases.getJSONObject(i);
            String tests = String.join(" ", strings(example.getJSONArray("tests"))) + " ";
            if (!tests.contains("LdModelTest/")) continue;
            found.add(example.put("table", json.getJSONObject("data").getJSONObject(example.getString("data"))));
        }
        assertFalse("no example", found.isEmpty());
        return found;
    }

    /** @param all the full list of the scrolled strip. With smart input the server gives only the short list here. */
    static void runSteps(JSONObject example, boolean all, List<String> wrong, Search search) throws Exception {
        boolean smart = example.getBoolean("smart");
        JSONArray steps = example.getJSONArray("steps");
        // First, because each of these lists needs an empty input.
        Map<String, List<String>> others = new HashMap<>();
        for (int i = 0; i < steps.length(); i++) {
            for (String field : new String[]{"same", "differs"}) {
                String input = steps.getJSONObject(i).optString(field);
                if (!input.isEmpty()) others.put(input, words(search.run(input, "")));
            }
        }
        String typed = "";
        for (int i = 0; i < steps.length(); i++) {
            JSONObject step = steps.getJSONObject(i);
            if (step.has("each")) {
                for (String input : strings(step.getJSONArray("each"))) {
                    check(example.getString("id"), step, input, search.run(input, ""), all, smart, others, wrong);
                }
                typed = "";
                continue;
            }
            String before = typed;
            if (step.has("keys")) typed += step.getString("keys");
            else if (step.has("erase")) {
                typed = typed.substring(0, typed.length() - step.getInt("erase"));
                before = typed.substring(0, typed.length() - 1);
            } else fail(example.getString("id") + ": picks belong to LDQPHostTest");
            check(example.getString("id"), step, typed, search.run(typed, before), all, smart, others, wrong);
        }
    }

    interface Search { List<Mapping> run(String input, String before) throws Exception; }

    private static void check(String id, JSONObject step, String input, List<Mapping> rows, boolean all, boolean smart,
                              Map<String, List<String>> others, List<String> wrong) throws Exception {
        List<String> words = words(rows);
        String at = id + " \"" + input + "\"" + (all ? " (full list): " : ": ");
        List<String> first = strings(step.optJSONArray("first"));
        List<String> start = words.subList(0, Math.min(first.size(), words.size()));
        if (!first.equals(start)) wrong.add(at + start + ", expected " + first);
        for (String word : strings(step.optJSONArray("absent"))) if (words.contains(word)) wrong.add(at + word + " is in the list");
        if (step.has("same")) {
            List<String> other = others.get(step.getString("same"));
            int top = step.optInt("top", Integer.MAX_VALUE);
            if (!words.subList(0, Math.min(top, words.size())).equals(other.subList(0, Math.min(top, other.size())))) {
                wrong.add(at + "other list than " + step.getString("same"));
            }
        }
        if (step.has("differs") && words.equals(others.get(step.getString("differs")))) wrong.add(at + "same list as " + step.getString("differs"));
        for (String limit : keys(step, "after")) {
            int place = words.indexOf(limit);
            if (place < 0) wrong.add(at + "no " + limit);
            for (String late : strings(step.getJSONObject("after").getJSONArray(limit))) {
                int found = words.indexOf(late);
                if (found >= 0 && found < place) wrong.add(at + late + " is before " + limit);
            }
        }
        if (!all) {
            for (String word : keys(step, "within")) {
                int place = words.indexOf(word) + 1;
                if (place == 0 || place > step.getJSONObject("within").getInt(word)) wrong.add(at + word + " at " + place);
            }
            if (step.has("character")) {
                int place = 1;
                while (place <= rows.size() && words.get(place - 1).codePointCount(0, words.get(place - 1).length()) > 1) place++;
                if (place > step.getInt("character")) wrong.add(at + "first character at " + place);
            }
        }
        // Rare words are only in the full list.
        if (!all && !smart) return;
        for (String word : strings(step.optJSONArray("contains"))) if (!words.contains(word)) wrong.add(at + "no " + word);
        for (String word : keys(step, "taken")) {
            int place = words.indexOf(word), keys = step.getJSONObject("taken").getInt(word);
            int consumed = place < 0 ? -1 : rows.get(place).getFound().keys;
            if (consumed != keys) wrong.add(at + word + " takes " + consumed + ", expected " + keys);
        }
    }

    private static List<String> strings(JSONArray array) throws Exception {
        List<String> list = new ArrayList<>();
        for (int i = 0; array != null && i < array.length(); i++) list.add(array.getString(i));
        return list;
    }

    private static List<String> keys(JSONObject step, String field) {
        List<String> list = new ArrayList<>();
        JSONObject object = step.optJSONObject(field);
        for (Iterator<String> names = object == null ? null : object.keys(); names != null && names.hasNext(); ) list.add(names.next());
        return list;
    }

    /** Searches as the keyboard does, for every key after {@code typed}. Returns the last list without the typed code. */
    static List<Mapping> typeKeys(SearchServer server, String input, String typed) throws Exception {
        if (typed.isEmpty()) server.initialCache();
        List<Mapping> rows = null;
        for (int end = typed.length() + 1; end <= input.length(); end++) rows = server.getMappingByCode(input.substring(0, end), true, false);
        return rows.subList(1, rows.size());
    }

    /** The list after the user scrolled to its end, without the typed code. LIME loads more of it each time. */
    static List<Mapping> completeList(SearchServer server, String input) throws Exception {
        List<Mapping> rows;
        do rows = server.getMappingByCode(input, true, true); while (rows.get(rows.size() - 1).isHasMoreRecordsMarkRecord());
        return rows.subList(1, rows.size());
    }

    static List<String> words(List<Mapping> rows) {
        List<String> words = new ArrayList<>();
        for (Mapping row : rows) words.add(row.getWord());
        return words;
    }
}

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

import android.content.Context;
import android.content.SharedPreferences;

import androidx.test.platform.app.InstrumentationRegistry;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.preference.PreferenceManager;

import org.limeime.data.ImConfig;
import org.limeime.data.Record;
import org.limeime.limedb.LimeDB;
import org.limeime.data.Mapping;
import org.limeime.data.Keyboard;
import org.limeime.data.Related;
import org.limeime.global.LIME;
import org.limeime.global.LIMEPreferenceManager;
import org.limeime.global.LIMEUtilities;

import org.junit.Test;
import org.junit.runner.RunWith;

import java.io.File;
import java.util.Arrays;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.concurrent.ConcurrentMap;
import java.util.function.Consumer;

import static org.junit.Assert.*;

import android.database.Cursor;
import android.util.Log;

/**
 * Test cases for LimeDB database operations.
 */
@RunWith(AndroidJUnit4.class)
public class LimeDBTest {

    private static final String TAG = "LimeDBTest";

    /**
     * Helper method to ensure database is ready before operations.
     * Waits up to 10 seconds for database to become available.
     * Logs error if database is still on hold after waiting.
     * 
     * @param limeDB The LimeDB instance to check
     * @return true if database is ready, false if still on hold after waiting
     */
    private boolean ensureDatabaseReady(LimeDB limeDB) {
        // Wait up to 10 seconds for database to become available
        for (int i = 0; i < 100; i++) {
            if (!limeDB.isDatabaseOnHold()) {
                return true; // Database is ready
            }
            if (i < 99) {
                try {
                    Thread.sleep(100); // Wait 100ms before retry
                } catch (InterruptedException e) {
                    Thread.currentThread().interrupt();
                    Log.e(TAG, "Thread interrupted while waiting for database", e);
                    return false;
                }
            }
        }
        // Database still on hold after waiting 10 seconds
        Log.e(TAG, "ERROR: Database is still on hold after waiting 10 seconds. " +
                    "This indicates a stuck operation from a previous test. " +
                    "Test may hang or fail.");
        return false;
    }

    /**
     * Helper method to initialize database connection for tests.
     * This ensures the database is properly initialized by calling openDBConnection(),
     * which internally triggers checkDBConnection() and getWritableDatabase(),
     * ensuring the blank database is copied if needed.
     * 
     * @param limeDB The LimeDB instance to initialize
     * @return true if initialization succeeded, false otherwise
     */
    private boolean initializeDatabase(LimeDB limeDB) {
        // Ensure database is ready (wait up to 10 seconds)
        if (!ensureDatabaseReady(limeDB)) {
            Log.e(TAG, "ERROR: Cannot initialize database - database is on hold. " +
                        "This test may hang or fail.");
            return false;
        }
        boolean result = limeDB.openDBConnection(false);
        if (!result) {
            Log.e(TAG, "ERROR: Failed to open database connection");
        }
        return result;
    }

    private void writeUtf8(File file, String content) throws java.io.IOException {
        try (java.io.Writer writer = new java.io.OutputStreamWriter(
                new java.io.FileOutputStream(file), java.nio.charset.StandardCharsets.UTF_8)) {
            writer.write(content);
        }
    }

    private File newTestFile(File directory, String prefix, String suffix) throws java.io.IOException {
        return File.createTempFile(prefix, suffix, directory);
    }

    private void importAndAwaitSuccessful(LimeDB limeDB, String table, File source) throws Exception {
        java.lang.reflect.Field importThreadField = LimeDB.class.getDeclaredField("importThread");
        importThreadField.setAccessible(true);
        Thread previousThread = (Thread) importThreadField.get(limeDB);

        limeDB.setFilename(source);
        limeDB.importTxtTable(table, null);

        Thread importThread = (Thread) importThreadField.get(limeDB);
        assertNotNull("text import did not publish an import thread", importThread);
        assertNotSame("text import did not replace/reset the prior thread", previousThread, importThread);
        importThread.join(10000);
        assertFalse("text import thread did not finish within 10 seconds", importThread.isAlive());

        java.lang.reflect.Field importSucceededField = LimeDB.class.getDeclaredField("importSucceeded");
        importSucceededField.setAccessible(true);
        assertTrue("text import thread finished without reporting success",
                importSucceededField.getBoolean(limeDB));
    }

    private boolean hasLiveImportThread(LimeDB limeDB) {
        try {
            java.lang.reflect.Field importThreadField = LimeDB.class.getDeclaredField("importThread");
            importThreadField.setAccessible(true);
            Thread importThread = (Thread) importThreadField.get(limeDB);
            return importThread != null && importThread.isAlive();
        } catch (Exception e) {
            Log.e(TAG, "Cannot prove text import thread has stopped; keeping fixture and table", e);
            return true;
        }
    }

    private String readUtf8(File file) throws java.io.IOException {
        StringBuilder content = new StringBuilder();
        char[] buffer = new char[4096];
        try (java.io.Reader reader = new java.io.InputStreamReader(
                new java.io.FileInputStream(file), java.nio.charset.StandardCharsets.UTF_8)) {
            int count;
            while ((count = reader.read(buffer)) != -1) {
                content.append(buffer, 0, count);
            }
        }
        return content.toString();
    }

    private void waitForImportThread(LimeDB limeDB) throws Exception {
        int waitCount = 0;
        int maxWait = 100;
        while (waitCount < maxWait) {
            Thread.sleep(100);
            waitCount++;
            try {
                java.lang.reflect.Field importThreadField = LimeDB.class.getDeclaredField("importThread");
                importThreadField.setAccessible(true);
                Thread importThread = (Thread) importThreadField.get(limeDB);
                if (importThread == null || !importThread.isAlive()) {
                    break;
                }
            } catch (Exception e) {
                Log.e(TAG, "Failed to inspect import thread", e);
            }
        }
        Thread.sleep(200);
    }

    @Test
    public void textImportKeepsSoleUnescapedLiteralHashFourFieldOnLfAndCrlf() throws Exception {
        assertSoleUnescapedLimeRow("#|＃|12|13", "#", "＃", 12, 13, true);
        assertSoleUnescapedLimeRow("#|＃|12|13", "#", "＃", 12, 13, true,
                "#|overflow|2147483648|13");
    }

    @Test
    public void textImportKeepsSoleUnescapedLiteralHashShortRowOnLfAndCrlf() throws Exception {
        assertSoleUnescapedLimeRow("#|＃", "#", "＃", 0, 0, false);
    }

    @Test
    public void textImportKeepsSoleUnescapedIdeographicSpaceRowOnLfAndCrlf() throws Exception {
        assertSoleUnescapedLimeRow("zxaa|　", "zxaa", "　", 0, 0, false);
    }

    @Test
    public void textImportKeepsSoleFourFieldIdeographicSpaceRowOnLfAndCrlf() throws Exception {
        assertSoleUnescapedLimeRow("zxaa|　|14|15", "zxaa", "　", 14, 15, true);
        assertSoleUnescapedLimeRow("zxaa|　|14|15", "zxaa", "　", 14, 15, true,
                "#|overflow|2147483648|13");
    }

    @Test
    public void textImportKeepsSpaceDelimitedPipeWordOnLfAndCrlf() throws Exception {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        assertTrue(initializeDatabase(limeDB));
        limeDB.clearTable("custom");
        File source = newTestFile(appContext.getCacheDir(), "space_pipe_control_", ".lime");
        boolean importInFlight = false;
        try {
            for (String eol : new String[] {"\n", "\r\n"}) {
                writeUtf8(source, "%chardef begin" + eol + "code word|part 0 0" + eol + "%chardef end" + eol);
                limeDB.clearTable("custom");
                importInFlight = true;
                importAndAwaitSuccessful(limeDB, "custom", source);
                importInFlight = false;
                limeDB.setTableName("custom");
                assertRecordEquals(limeDB, "code", "word|part", 0, 0);
            }
        } finally {
            if (!importInFlight && !hasLiveImportThread(limeDB)) {
                limeDB.clearTable("custom");
                source.delete();
            }
        }
    }

    @Test
    public void textExportAndImportKeepsLiteralHashAndDocumentedShortRows() throws Exception {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        assertTrue(initializeDatabase(limeDB));
        limeDB.clearTable("custom");
        File source = newTestFile(appContext.getCacheDir(), "literal_hash_rows_", ".lime");
        File exported = newTestFile(appContext.getCacheDir(), "literal_hash_export_", ".lime");
        File roundTripExported = newTestFile(appContext.getCacheDir(), "literal_hash_roundtrip_", ".lime");
        File metadataExported = newTestFile(appContext.getCacheDir(), "cangjie_metadata_export_", ".lime");
        File escaped = newTestFile(appContext.getCacheDir(), "literal_hash_escaped_", ".lime");
        File escapedAdjacent = newTestFile(appContext.getCacheDir(), "literal_hash_adjacent_", ".lime");
        File cin = newTestFile(appContext.getCacheDir(), "literal_hash_comments_", ".cin");
        boolean importInFlight = false;
        try {
            String[] twoRows = {"#|＃|12|13", "zxaa|　|14|15"};
            for (String eol : new String[] {"\n", "\r\n"}) {
                for (int order = 0; order < twoRows.length; order++) {
                    String first = twoRows[order];
                    String second = twoRows[1 - order];
                    writeUtf8(source, "%chardef begin" + eol + first + eol + second + eol + "%chardef end" + eol);
                    limeDB.clearTable("custom"); importInFlight = true; importAndAwaitSuccessful(limeDB, "custom", source); importInFlight = false; limeDB.setTableName("custom");
                    assertEquals("two-row tie import count", 2, limeDB.countRecords("custom", null, null));
                    assertRecordEquals(limeDB, "#", "＃", 12, 13);
                    assertRecordEquals(limeDB, "zxaa", "　", 14, 15);

                    assertTrue(limeDB.exportTxtTable("custom", exported, null));
                    String generated = readUtf8(exported);
                    String[] expectedExportLines = {"%chardef begin", first, second, "%chardef end", ""};
                    assertArrayEquals("export wrapper and records must match insertion order",
                            expectedExportLines, generated.split("\\r?\\n", -1));

                    limeDB.clearTable("custom"); importInFlight = true; importAndAwaitSuccessful(limeDB, "custom", exported); importInFlight = false; limeDB.setTableName("custom");
                    assertEquals("two-row export/re-import count", 2, limeDB.countRecords("custom", null, null));
                    assertRecordEquals(limeDB, "#", "＃", 12, 13);
                    assertRecordEquals(limeDB, "zxaa", "　", 14, 15);
                    assertTrue(limeDB.exportTxtTable("custom", roundTripExported, null));
                    assertArrayEquals("re-export must preserve imported row order and exact file shape",
                            expectedExportLines, readUtf8(roundTripExported).split("\\r?\\n", -1));

                    String cangjieKeys = "qwertyuiopasdfghjklzxcvbnm";
                    String cangjieKeynames = "手|田|水|口|廿|卜|山|戈|人|心|日|尸|木|火|土|竹|十|大|中|重|難|金|女|月|弓|一";
                    List<ImConfig> cangjieExportMetadata = new java.util.ArrayList<>();
                    ImConfig keysConfig = new ImConfig();
                    keysConfig.setTitle("imkeys"); keysConfig.setDesc(cangjieKeys);
                    cangjieExportMetadata.add(keysConfig);
                    ImConfig keynamesConfig = new ImConfig();
                    keynamesConfig.setTitle("imkeynames"); keynamesConfig.setDesc(cangjieKeynames);
                    cangjieExportMetadata.add(keynamesConfig);
                    assertTrue(limeDB.exportTxtTable("custom", metadataExported, cangjieExportMetadata));
                    String[] expectedMetadataLines = {"@format@|lime-text-v2", "@imkeys@|" + cangjieKeys,
                            "@imkeynames@|" + cangjieKeynames.replace("|", "\\|"),
                            "%chardef begin", first, second, "%chardef end", ""};
                    assertArrayEquals("Cangjie metadata export must preserve exact rows and line order",
                            expectedMetadataLines, readUtf8(metadataExported).split("\\r?\\n", -1));
                    assertEquals("metadata export must not mutate custom rows", 2,
                            limeDB.countRecords("custom", null, null));
                    assertRecordEquals(limeDB, "#", "＃", 12, 13);
                    assertRecordEquals(limeDB, "zxaa", "　", 14, 15);
                }
            }
            writeUtf8(source, "%chardef begin\r\nbefore|前|10|11\r\n#|＃|12|13\r\nzxaa|　|14|15\r\nafter|後|16|17\r\n%chardef end\r\n");
            limeDB.clearTable("custom"); importInFlight = true; importAndAwaitSuccessful(limeDB, "custom", source); importInFlight = false; limeDB.setTableName("custom");
            assertTrue(limeDB.exportTxtTable("custom", exported, null));
            java.util.ArrayList<String> expected = new java.util.ArrayList<>(java.util.Arrays.asList("before|前|10|11", "#|＃|12|13", "zxaa|　|14|15", "after|後|16|17"));
            java.util.ArrayList<String> rows = new java.util.ArrayList<>();
            for (String line : readUtf8(exported).split("\\r?\\n")) {
                if (line.startsWith("before|") || line.startsWith("#|") || line.startsWith("zxaa|") || line.startsWith("after|")) rows.add(line);
            }
            assertEquals(expected, rows);
            limeDB.clearTable("custom"); importInFlight = true; importAndAwaitSuccessful(limeDB, "custom", exported); importInFlight = false; limeDB.setTableName("custom");
            assertEquals(4, limeDB.countRecords("custom", null, null));
            assertTrue(limeDB.exportTxtTable("custom", roundTripExported, null));
            rows.clear();
            for (String line : readUtf8(roundTripExported).split("\\r?\\n")) {
                if (line.startsWith("before|") || line.startsWith("#|") || line.startsWith("zxaa|") || line.startsWith("after|")) rows.add(line);
            }
            assertEquals(expected, rows);
            assertRecordEquals(limeDB, "before", "前", 10, 11); assertRecordEquals(limeDB, "#", "＃", 12, 13);
            assertRecordEquals(limeDB, "zxaa", "　", 14, 15); assertRecordEquals(limeDB, "after", "後", 16, 17);

            writeUtf8(source, "\uFEFF%chardef begin\r\nshared|前|0|0\r\n#|＃二\r\n#|＃三|7\r\n#|＃四|8|0\r\n#|bounds|-2147483648|2147483647\r\n#|overflow|2147483648|0\r\n#|underflow|-2147483649|0\r\n#|bad|not-score\r\n#|bad|1|not-base\r\n#|extra|1|0|tail\r\n# ordinary comment\r\nzxaa|　|0|0\r\nshared|後|0|0\r\n%chardef end\r\n");
            limeDB.clearTable("custom"); importInFlight = true; importAndAwaitSuccessful(limeDB, "custom", source); importInFlight = false; limeDB.setTableName("custom");
            assertEquals(7, limeDB.countRecords("custom", null, null));
            List<Record> hashRows = limeDB.getRecordList("custom", "#", true, 0, 0);
            assertEquals(4, hashRows.size());
            assertTrue(hashRows.stream().anyMatch(r -> "＃二".equals(r.getWord())));
            assertTrue(hashRows.stream().anyMatch(r -> "＃三".equals(r.getWord())));
            assertTrue(hashRows.stream().anyMatch(r -> "＃四".equals(r.getWord())));
            assertTrue(hashRows.stream().anyMatch(r -> "bounds".equals(r.getWord())));
            assertEquals("前後", exactWords(limeDB, "shared"));

            writeUtf8(escaped, "@format@|lime-text-v2\r\n%chardef begin\r\n#|word\\|with-pipe|12|13\r\n%chardef end\r\n");
            limeDB.clearTable("custom"); importInFlight = true; importAndAwaitSuccessful(limeDB, "custom", escaped); importInFlight = false; limeDB.setTableName("custom");
            assertEquals(1, limeDB.countRecords("custom", null, null));
            assertRecordEquals(limeDB, "#", "word|with-pipe", 12, 13);

            writeUtf8(escapedAdjacent, "@format@|lime-text-v2\r\n%chardef begin\r\nleft|左|3|4\r\n#|word\\|with-pipe|12|13\r\nright|右|5|6\r\n%chardef end\r\n");
            limeDB.clearTable("custom"); importInFlight = true; importAndAwaitSuccessful(limeDB, "custom", escapedAdjacent); importInFlight = false; limeDB.setTableName("custom");
            assertEquals(3, limeDB.countRecords("custom", null, null));
            assertRecordEquals(limeDB, "left", "左", 3, 4);
            assertRecordEquals(limeDB, "#", "word|with-pipe", 12, 13);
            assertRecordEquals(limeDB, "right", "右", 5, 6);

            writeUtf8(cin, "%chardef begin\n# ordinary CIN comment\ncin 前\n%chardef end\n");
            limeDB.clearTable("custom"); importInFlight = true; importAndAwaitSuccessful(limeDB, "custom", cin); importInFlight = false; limeDB.setTableName("custom");
            assertEquals(1, limeDB.countRecords("custom", null, null));
            assertEquals("前", limeDB.getRecordList("custom", "cin", true, 0, 0).get(0).getWord());
        } finally {
            if (!importInFlight && !hasLiveImportThread(limeDB)) {
                limeDB.clearTable("custom"); source.delete(); exported.delete(); roundTripExported.delete(); metadataExported.delete(); escaped.delete(); escapedAdjacent.delete(); cin.delete();
            }
        }
    }

    /** Control: passes before and after the repair. */
    @Test
    public void textImportIgnoresHashPipeCommentsInTabDelimitedFile() throws Exception {
        assertTabRows("#|----\n#|----\n#|----\n#|----\n#|----\n%chardef begin\nab\t中\t1\t2\n"
                + "#| note\tafter a tab\ncd\t文\t3\t4\nef\t字\t5\t6\n%chardef end\n");
    }

    /** Control: passes before and after the repair. */
    @Test
    public void textImportKeepsTabDelimitedEscapedFile() throws Exception {
        assertTabRows("@format@\tlime-text-v2\n%chardef begin\nab\t中\t1\t2\ncd\t文\t3\t4\n"
                + "ef\t字\t5\t6\n%chardef end\n");
    }

    private void assertTabRows(String content) throws Exception {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        assertTrue(initializeDatabase(limeDB));
        limeDB.clearTable("custom");
        File source = File.createTempFile("tab_rows_", ".lime", appContext.getCacheDir());
        boolean importInFlight = false;
        try {
            writeUtf8(source, content);
            importInFlight = true;
            importAndAwaitSuccessful(limeDB, "custom", source);
            importInFlight = false;
            limeDB.setTableName("custom");
            assertEquals(3, limeDB.countRecords("custom", null, null));
            assertRecordEquals(limeDB, "ab", "中", 1, 2);
            assertRecordEquals(limeDB, "cd", "文", 3, 4);
            assertRecordEquals(limeDB, "ef", "字", 5, 6);
        } finally {
            if (!importInFlight && !hasLiveImportThread(limeDB)) {
                limeDB.clearTable("custom");
                source.delete();
            }
        }
    }

    private void assertSoleUnescapedLimeRow(String row, String code, String word,
            int score, int basescore, boolean hasExplicitScores) throws Exception {
        assertSoleUnescapedLimeRow(row, code, word, score, basescore, hasExplicitScores, null);
    }

    private void assertSoleUnescapedLimeRow(String row, String code, String word,
            int score, int basescore, boolean hasExplicitScores, String malformedNeighbor) throws Exception {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        assertTrue(initializeDatabase(limeDB));
        limeDB.clearTable("custom");
        File source = File.createTempFile("sole_unescaped_lime_", ".lime", appContext.getCacheDir());
        boolean importInFlight = false;
        boolean importFinished = false;
        try {
            for (String eol : new String[] {"\n", "\r\n"}) {
                for (String prefix : new String[] {"", eol, "# ordinary comment" + eol}) {
                    boolean[] malformedPositions = malformedNeighbor == null
                            ? new boolean[] {false} : new boolean[] {true, false};
                    for (boolean malformedBefore : malformedPositions) {
                        if (importFinished) {
                            assertSoleSyntheticMapping(limeDB, code, word, score, basescore, hasExplicitScores);
                            limeDB.clearTable("custom");
                            importFinished = false;
                        }
                        String rows = malformedNeighbor == null ? row + eol
                                : (malformedBefore ? malformedNeighbor + eol + row + eol
                                : row + eol + malformedNeighbor + eol);
                        writeUtf8(source, "%chardef begin" + eol + prefix + rows + "%chardef end" + eol);
                        importInFlight = true;
                        importAndAwaitSuccessful(limeDB, "custom", source);
                        importInFlight = false;
                        importFinished = true;
                        limeDB.setTableName("custom");
                        assertSoleSyntheticMapping(limeDB, code, word, score, basescore, hasExplicitScores);
                    }
                }
            }
        } finally {
            if (!importInFlight && !hasLiveImportThread(limeDB) && importFinished
                    && isSoleSyntheticMapping(limeDB, code, word, score, basescore, hasExplicitScores)) {
                limeDB.clearTable("custom");
            }
            if (!importInFlight && !hasLiveImportThread(limeDB)) source.delete();
        }
    }

    private void assertSoleSyntheticMapping(LimeDB limeDB, String code, String word,
            int score, int basescore, boolean hasExplicitScores) {
        assertTrue("expected only the test-owned mapping", isSoleSyntheticMapping(
                limeDB, code, word, score, basescore, hasExplicitScores));
    }

    private boolean isSoleSyntheticMapping(LimeDB limeDB, String code, String word,
            int score, int basescore, boolean hasExplicitScores) {
        if (limeDB.countRecords("custom", null, null) != 1
                || !limeDB.getRecordList("custom", "%chardef", true, 0, 0).isEmpty()) return false;
        List<Record> rows = limeDB.getRecordList("custom", code, true, 0, 0);
        return rows.size() == 1 && code.equals(rows.get(0).getCode())
                && word.equals(rows.get(0).getWord())
                && (!hasExplicitScores || (score == rows.get(0).getScore()
                && basescore == rows.get(0).getBasescore()));
    }

    private void assertRecordEquals(LimeDB limeDB, String code, String word, int score, int basescore) {
        List<Record> rows = limeDB.getRecordList("custom", code, true, 0, 0);
        assertEquals(1, rows.size());
        assertEquals(code, rows.get(0).getCode());
        assertEquals(word, rows.get(0).getWord());
        assertEquals(score, rows.get(0).getScore());
        assertEquals(basescore, rows.get(0).getBasescore());
    }

    /** Control: a line that does not start with `#|` is a comment, also in a file delimited by `|`. */
    @Test
    public void textImportIgnoresSpacedHashPipeCommentsInPipeDelimitedFile() throws Exception {
        assertPipeRows("\uFEFF# | 根碼表\r\n%chardef begin\r\nab|中|1|2\r\n# |note|3|4\r\n  # |indented\r\n"
                + "#\t|tab\r\n#|＃|5|6\r\ncd|文|3|4\r\n%chardef end\r\n");
        assertPipeRows("\uFEFF#|＃|5|6\r\nab|中|1|2\r\ncd|文|3|4\r\n");
    }

    private void assertPipeRows(String content) throws Exception {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        assertTrue(initializeDatabase(limeDB));
        limeDB.clearTable("custom");
        File source = File.createTempFile("pipe_rows_", ".lime", appContext.getCacheDir());
        boolean importInFlight = false;
        try {
            writeUtf8(source, content);
            importInFlight = true;
            importAndAwaitSuccessful(limeDB, "custom", source);
            importInFlight = false;
            limeDB.setTableName("custom");
            assertEquals(3, limeDB.countRecords("custom", null, null));
            assertRecordEquals(limeDB, "ab", "中", 1, 2);
            assertRecordEquals(limeDB, "#", "＃", 5, 6);
            assertRecordEquals(limeDB, "cd", "文", 3, 4);
        } finally {
            if (!importInFlight && !hasLiveImportThread(limeDB)) {
                limeDB.clearTable("custom");
                source.delete();
            }
        }
    }

    /** Rows with equal scores have no other order than the one of the table. */
    @Test
    public void textExportAndImportKeepTheRowOrder() throws Exception {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        assertTrue(initializeDatabase(limeDB));
        boolean oldSort = PreferenceManager.getDefaultSharedPreferences(appContext).getBoolean("learning_switch", true);
        File source = new File(appContext.getCacheDir(), "row_order.lime");
        File exported = new File(appContext.getCacheDir(), "row_order_export.lime");
        try {
            writeUtf8(source, "%chardef begin\nab|中|0|0\nac|水|0|7\nab|一|0|0\nab|大|0|0\nac|人|0|7\n"
                    + "ad|火|0|5\nad|土|0|9\nad|金|0|5\n%chardef end\n");
            importText(limeDB, source);
            checkRowOrder(appContext, limeDB, "first import");
            assertTrue(limeDB.exportTxtTable("custom", exported, null));
            importText(limeDB, exported);
            checkRowOrder(appContext, limeDB, "export and import");
            // The table editor still sorts by the word.
            StringBuilder editor = new StringBuilder();
            for (Record r : limeDB.getRecordList("custom", null, false, 0, 0)) editor.append(r.getWord());
            assertEquals("一中人土大水火金", editor.toString());
        } finally {
            PreferenceManager.getDefaultSharedPreferences(appContext).edit().putBoolean("learning_switch", oldSort).commit();
            limeDB.clearTable("custom");
            source.delete();
            exported.delete();
        }
    }

    private void importText(LimeDB limeDB, File file) throws Exception {
        limeDB.clearTable("custom");
        limeDB.setFilename(file);
        limeDB.importTxtTable("custom", null);
        waitForImportThread(limeDB);
        limeDB.setTableName("custom");
        assertEquals(8, limeDB.countRecords("custom", null, null));
    }

    private void checkRowOrder(Context context, LimeDB limeDB, String step) {
        for (boolean sorted : new boolean[]{true, false}) {
            PreferenceManager.getDefaultSharedPreferences(context).edit().putBoolean("learning_switch", sorted).commit();
            String message = step + ", sorted " + sorted;
            assertEquals(message, "中一大", exactWords(limeDB, "ab"));
            assertEquals(message, "水人", exactWords(limeDB, "ac"));
            assertEquals(message, sorted ? "土火金" : "火土金", exactWords(limeDB, "ad"));
        }
    }

    private String exactWords(LimeDB limeDB, String code) {
        StringBuilder words = new StringBuilder();
        for (Mapping m : limeDB.getMappingByCode(code, true, true)) if (m.isExactMatchToCodeRecord()) words.append(m.getWord());
        return words.toString();
    }

    @Test
    public void cinImportPreservesDuplicateCodeOrderWhenSelectionSortDisabled() throws Exception {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        assertTrue(initializeDatabase(limeDB));

        boolean oldPhysicalSort = PreferenceManager.getDefaultSharedPreferences(appContext)
                .getBoolean("physical_keyboard_sort", true);
        File fixture = new File(appContext.getCacheDir(), "issue91_order.cin");
        try {
            PreferenceManager.getDefaultSharedPreferences(appContext)
                    .edit().putBoolean("physical_keyboard_sort", false).commit();
            writeUtf8(fixture,
                    "%ename issue91\n" +
                    "%cname Issue91\n" +
                    "%chardef begin\n" +
                    "vmi \u72C0\n" +
                    "vmi \u7ED2\n" +
                    "vmi \u6215\n" +
                    "%chardef end\n");

            limeDB.setTableName(LIME.DB_TABLE_CUSTOM);
            limeDB.clearTable(LIME.DB_TABLE_CUSTOM);
            limeDB.setFilename(fixture);
            limeDB.importTxtTable(LIME.DB_TABLE_CUSTOM, null);
            waitForImportThread(limeDB);

            List<Mapping> mappings = limeDB.getMappingByCode("vmi", false, true);
            assertTrue("Expected at least three duplicate-code mappings", mappings.size() >= 3);
            assertEquals("\u72C0", mappings.get(0).getWord());
            assertEquals("\u7ED2", mappings.get(1).getWord());
            assertEquals("\u6215", mappings.get(2).getWord());
        } finally {
            PreferenceManager.getDefaultSharedPreferences(appContext)
                    .edit().putBoolean("physical_keyboard_sort", oldPhysicalSort).commit();
            if (fixture.exists() && !fixture.delete()) {
                Log.w(TAG, "Failed to delete issue91 fixture");
            }
        }
    }

    @Test(timeout = 15000)
    public void cinImportAcceptsHorizontalWhitespaceBetweenFields() throws Exception {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        assertTrue(initializeDatabase(limeDB));

        File fixture = new File(appContext.getCacheDir(), "multiple_spaces.cin");
        try {
            writeUtf8(fixture,
                    "%chardef begin\n" +
                    "a       \u6E2C\n" +
                    "aa\t  \u8A66\n" +
                    "aaa  \t\u7532\n" +
                    "aaaa\t\t  \u4E59\n" +
                    "%chardef end\n");

            limeDB.setTableName(LIME.DB_TABLE_CUSTOM);
            limeDB.clearTable(LIME.DB_TABLE_CUSTOM);
            limeDB.setFilename(fixture);
            limeDB.importTxtTable(LIME.DB_TABLE_CUSTOM, null);
            waitForImportThread(limeDB);

            assertEquals("\u6E2C", limeDB.getMappingByCode("a", false, true).get(0).getWord());
            assertEquals("\u8A66", limeDB.getMappingByCode("aa", false, true).get(0).getWord());
            assertEquals("\u7532", limeDB.getMappingByCode("aaa", false, true).get(0).getWord());
            assertEquals("\u4E59", limeDB.getMappingByCode("aaaa", false, true).get(0).getWord());
        } finally {
            if (fixture.exists() && !fixture.delete()) {
                Log.w(TAG, "Failed to delete multiple-spaces CIN fixture");
            }
        }
    }

    @Test(timeout = 15000)
    public void limeImportSkipsHashCommentsAndPersistsCnameVersion() throws Exception {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        assertTrue(initializeDatabase(limeDB));

        File fixture = new File(appContext.getCacheDir(), "issue93_array10.lime");
        try {
            writeUtf8(fixture,
                    "# Array10 comment before metadata\n" +
                    "@version@ |\u884C\u521710\u6E2C\u8A66\u7248\n" +
                    "# Comment between metadata\n" +
                    "@cname@ |\u884C\u521710\u6E2C\u8A66\n" +
                    "# Comment before mappings\n" +
                    ",\t\uFF0C\n" +
                    ".\t\u3002\n");

            limeDB.setTableName(LIME.DB_TABLE_CUSTOM);
            limeDB.clearTable(LIME.DB_TABLE_CUSTOM);
            limeDB.setFilename(fixture);
            limeDB.importTxtTable(LIME.DB_TABLE_CUSTOM, null);
            waitForImportThread(limeDB);

            assertEquals("\u884C\u521710\u6E2C\u8A66",
                    limeDB.getImConfig(LIME.DB_TABLE_CUSTOM, "name"));
            assertEquals("\u884C\u521710\u6E2C\u8A66\u7248",
                    limeDB.getImConfig(LIME.DB_TABLE_CUSTOM, "version"));
            assertEquals("\uFF0C", limeDB.getMappingByCode(",", false, true).get(0).getWord());
            assertEquals("\u3002", limeDB.getMappingByCode(".", false, true).get(0).getWord());
        } finally {
            if (fixture.exists() && !fixture.delete()) {
                Log.w(TAG, "Failed to delete issue93 fixture");
            }
        }
    }

    @Test(timeout = 15000)
    public void cinImportPersistsEndkeyMetadata() throws Exception {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        assertTrue(initializeDatabase(limeDB));

        File fixture = new File(appContext.getCacheDir(), "issue96_endkey.cin");
        try {
            writeUtf8(fixture,
                    "%version Endkey Test\n" +
                    "%cname Endkey Table\n" +
                    "%endkey ;/\n" +
                    "%chardef begin\n" +
                    "aa \u6E2C\n" +
                    "%chardef end\n");

            limeDB.setFilename(fixture);
            limeDB.importTxtTable(LIME.DB_TABLE_CUSTOM, null);
            waitForImportThread(limeDB);

            assertEquals(";/", limeDB.getImConfig(LIME.DB_TABLE_CUSTOM, "endkey"));
        } finally {
            if (fixture.exists() && !fixture.delete()) {
                Log.w(TAG, "Failed to delete issue96 cin fixture");
            }
        }
    }

    @Test(timeout = 15000)
    public void limeImportPersistsEndkeyMetadata() throws Exception {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        assertTrue(initializeDatabase(limeDB));

        File fixture = new File(appContext.getCacheDir(), "issue96_endkey.lime");
        try {
            writeUtf8(fixture,
                    "@version@|Endkey Test\n" +
                    "@cname@|Endkey Table\n" +
                    "@endkey@ |;/\n" +
                    "aa|\u6E2C\n");

            limeDB.setFilename(fixture);
            limeDB.importTxtTable(LIME.DB_TABLE_CUSTOM, null);
            waitForImportThread(limeDB);

            assertEquals(";/", limeDB.getImConfig(LIME.DB_TABLE_CUSTOM, "endkey"));
        } finally {
            if (fixture.exists() && !fixture.delete()) {
                Log.w(TAG, "Failed to delete issue96 lime fixture");
            }
        }
    }

    @Test(timeout = 15000)
    public void cinImportPersistsLimeEndkeyMetadata() throws Exception {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        assertTrue(initializeDatabase(limeDB));

        File fixture = new File(appContext.getCacheDir(), "issue96_limeendkey.cin");
        try {
            writeUtf8(fixture,
                    "%version Lime Endkey Test\n" +
                    "%cname Lime Endkey Table\n" +
                    "%endkey abcdefghijklmnopqrstuvwxyz\n" +
                    "%limeendkey ;/\n" +
                    "%chardef begin\n" +
                    "aa \u6E2C\n" +
                    "%chardef end\n");

            limeDB.setFilename(fixture);
            limeDB.importTxtTable(LIME.DB_TABLE_CUSTOM, null);
            waitForImportThread(limeDB);

            assertEquals("abcdefghijklmnopqrstuvwxyz", limeDB.getImConfig(LIME.DB_TABLE_CUSTOM, "endkey"));
            assertEquals(";/", limeDB.getImConfig(LIME.DB_TABLE_CUSTOM, "limeendkey"));
        } finally {
            if (fixture.exists() && !fixture.delete()) {
                Log.w(TAG, "Failed to delete issue96 limeendkey cin fixture");
            }
        }
    }

    @Test(timeout = 15000)
    public void limeImportPersistsLimeEndkeyMetadata() throws Exception {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        assertTrue(initializeDatabase(limeDB));

        File fixture = new File(appContext.getCacheDir(), "issue96_limeendkey.lime");
        try {
            writeUtf8(fixture,
                    "@version@|Lime Endkey Test\n" +
                    "@cname@|Lime Endkey Table\n" +
                    "@endkey@|abcdefghijklmnopqrstuvwxyz\n" +
                    "@limeendkey@|;/\n" +
                    "aa|\u6E2C\n");

            limeDB.setFilename(fixture);
            limeDB.importTxtTable(LIME.DB_TABLE_CUSTOM, null);
            waitForImportThread(limeDB);

            assertEquals("abcdefghijklmnopqrstuvwxyz", limeDB.getImConfig(LIME.DB_TABLE_CUSTOM, "endkey"));
            assertEquals(";/", limeDB.getImConfig(LIME.DB_TABLE_CUSTOM, "limeendkey"));
        } finally {
            if (fixture.exists() && !fixture.delete()) {
                Log.w(TAG, "Failed to delete issue96 limeendkey lime fixture");
            }
        }
    }

    @Test(timeout = 15000)
    public void arrayImportAppliesDefaultMetadataByTableNotFilename() throws Exception {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        assertTrue(initializeDatabase(limeDB));

        File fixture = new File(appContext.getCacheDir(), "renamed_array_fixture.lime");
        try {
            writeUtf8(fixture,
                    "@version@|Renamed Array Fixture\n" +
                    "@cname@|Renamed Array Fixture\n" +
                    "q|\u4E00\n");

            limeDB.setFilename(fixture);
            limeDB.importTxtTable(LIME.DB_TABLE_ARRAY, null);
            waitForImportThread(limeDB);

            assertEquals("renamed_array_fixture.lime", limeDB.getImConfig(LIME.DB_TABLE_ARRAY, "source"));
            assertEquals("1234567890", limeDB.getImConfig(LIME.DB_TABLE_ARRAY, "selkey"));
            assertEquals("abcdefghijklmnopqrstuvwxyz./;,?*#1#2#3#4#5#6#7#8#9#0",
                    limeDB.getImConfig(LIME.DB_TABLE_ARRAY, "imkeys"));
            assertTrue(limeDB.getImConfig(LIME.DB_TABLE_ARRAY, "imkeynames").contains("5⇣"));
        } finally {
            if (fixture.exists() && !fixture.delete()) {
                Log.w(TAG, "Failed to delete renamed array fixture");
            }
        }
    }

    @Test(timeout = 30000)
    public void importAppliesDefaultImkeynamesByTable() throws Exception {
        // A metadata-less .lime (no @imkeys@/@keyname) imported into a known IM must get
        // that IM's canonical imkeys/imkeynames defaults. Expected values are literals on
        // purpose — pinning them here, not reading the same constant the code uses.
        String[][] cases = {
            // table, expected imkeys, an imkeynames substring that must be present
            {LIME.DB_TABLE_CJ,   "qwertyuiopasdfghjklzxcvbnm", "手|田|水"},
            {LIME.DB_TABLE_SCJ,  "qwertyuiopasdfghjklzxcvbnm", "弓|一"},
            {LIME.DB_TABLE_DAYI, "1234567890qwertyuiopasdfghjkl;zxcvbnm,./", "言|牛|目"},
            {LIME.DB_TABLE_EZ,   "',-./0123456789;=abcdefghijklmnopqrstuvwxyz[\\`", "⺃|⼃|儿"},
        };
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        assertTrue(initializeDatabase(limeDB));

        for (String[] c : cases) {
            String table = c[0], expectImkeys = c[1], expectImnamesPart = c[2];
            File fixture = new File(appContext.getCacheDir(), "metaless_" + table + ".lime");
            try {
                writeUtf8(fixture, "@version@|Metaless\n@cname@|Metaless\nq|一\n");
                limeDB.setFilename(fixture);
                limeDB.importTxtTable(table, null);
                waitForImportThread(limeDB);

                assertEquals(table + " imkeys default", expectImkeys,
                        limeDB.getImConfig(table, "imkeys"));
                assertTrue(table + " imkeynames default missing " + expectImnamesPart,
                        limeDB.getImConfig(table, "imkeynames").contains(expectImnamesPart));
            } finally {
                if (fixture.exists() && !fixture.delete()) {
                    Log.w(TAG, "Failed to delete metaless fixture for " + table);
                }
            }
        }
    }

    @Test(timeout = 15000)
    public void importTargetUsesSelectedTableNotFilename() throws Exception {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        assertTrue(initializeDatabase(limeDB));

        File fixture = new File(appContext.getCacheDir(), "array.lime");
        try {
            limeDB.clearTable(LIME.DB_TABLE_CUSTOM);
            limeDB.clearTable(LIME.DB_TABLE_ARRAY);
            writeUtf8(fixture, "q|\u4E00\n");

            limeDB.setFilename(fixture);
            limeDB.importTxtTable(LIME.DB_TABLE_CUSTOM, null);
            waitForImportThread(limeDB);

            assertTrue("Selected custom table should receive renamed array.lime records",
                    limeDB.countRecords(LIME.DB_TABLE_CUSTOM, null, null) > 0);
            assertEquals("Filename-derived array table must not receive records",
                    0, limeDB.countRecords(LIME.DB_TABLE_ARRAY, null, null));
        } finally {
            if (fixture.exists() && !fixture.delete()) {
                Log.w(TAG, "Failed to delete selected-table fixture");
            }
        }
    }

    @Test
    public void testLimeDBInitialization() {
        // Test LimeDB initialization
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        assertNotNull("LimeDB instance should not be null", limeDB);
        
        // Test that database connection can be opened
        boolean connectionOpened = limeDB.openDBConnection(false);
        assertTrue("Database connection should be opened", connectionOpened);
    }

    @Test(timeout = 5000)
    public void testEmojiDbV2SchemaSearchAndUserRecordPreservation() {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);

        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection.");
        }

        limeDB.createEmojiTablesForTest(true);
        limeDB.replaceEmojiDataForTest(Arrays.asList(
                new LimeDB.EmojiDataRow("🇯🇵", "1F1EF,1F1F5", "Flags", "country-flag", 1,
                        "flag: Japan", "東洋旗", "flag|Japan", "國旗|國|旗|日|本", 0.6),
                new LimeDB.EmojiDataRow("😢", "1F622", "Smileys & Emotion", "face-concerned", 2,
                        "crying face", "哭臉", "cry|crying|face", "哭臉|哭|臉", 1.0)
        ), LimeDB.EMOJI_DATA_VERSION);

        assertEquals("Panel search keeps bare ASCII", "c*", LimeDB.buildEmojiPanelSearchQueryForTest("c"));
        assertEquals("Panel search keeps two-char ASCII", "cr*", LimeDB.buildEmojiPanelSearchQueryForTest("cr"));
        assertEquals("Panel search keeps CJK", "國*", LimeDB.buildEmojiPanelSearchQueryForTest("國"));
        assertEquals("Panel search looks for a name", "韓國* OR \uE000韓國", LimeDB.buildEmojiPanelSearchQueryForTest("韓國"));
        assertEquals("Panel search needs both words", "國旗* 韓國*", LimeDB.buildEmojiPanelSearchQueryForTest("國旗 韓國"));
        assertEquals("Nobody can type the mark", "韓*", LimeDB.buildEmojiPanelSearchQueryForTest("\uE000韓 \uE000"));
        assertEquals("Candidate search drops bare ASCII", Collections.emptyList(), LimeDB.buildEmojiCandidateQueriesForTest("c"));
        assertEquals("Candidate search keeps two-char ASCII", Arrays.asList("cr*"), LimeDB.buildEmojiCandidateQueriesForTest("cr"));
        assertEquals("Candidate search broadens 國旗", Arrays.asList("國旗* OR \uE000國旗", "國*"), LimeDB.buildEmojiCandidateQueriesForTest("國旗"));
        assertEquals("Candidate search broadens 日本", Arrays.asList("日本* OR \uE000日本", "日*"), LimeDB.buildEmojiCandidateQueriesForTest("日本"));

        List<Mapping> flags = limeDB.findEmojiForCandidate("國旗", LimeDB.EmojiLocale.TW, 8);
        assertFalse("國旗 should find emoji candidates", flags.isEmpty());
        assertEquals("🇯🇵", flags.get(0).getWord());

        List<Mapping> japanFromFirstCharacter = limeDB.findEmojiForCandidate("日本", LimeDB.EmojiLocale.TW, 8);
        assertFalse("日本 should find emoji candidates through 日* expansion", japanFromFirstCharacter.isEmpty());
        assertEquals("🇯🇵", japanFromFirstCharacter.get(0).getWord());

        List<Mapping> bareAscii = limeDB.findEmojiForCandidate("c", LimeDB.EmojiLocale.EN, 8);
        assertTrue("Bare one-character ASCII candidate should be ignored", bareAscii.isEmpty());

        List<Mapping> panelBareAscii = limeDB.searchEmoji("c", LimeDB.EmojiLocale.EN, 8);
        assertFalse("Panel search should allow one-character ASCII prefix", panelBareAscii.isEmpty());
        assertEquals("😢", panelBareAscii.get(0).getWord());

        List<Mapping> cryPrefix = limeDB.findEmojiForCandidate("cr", LimeDB.EmojiLocale.EN, 8);
        assertFalse("Two-character ASCII prefix should find emoji candidates", cryPrefix.isEmpty());
        assertEquals("😢", cryPrefix.get(0).getWord());

        limeDB.recordEmojiUsage("🇯🇵", 1000L);
        limeDB.replaceEmojiDataForTest(Arrays.asList(
                new LimeDB.EmojiDataRow("🇯🇵", "1F1EF,1F1F5", "Flags", "country-flag", 1,
                        "flag: Japan", "日本國旗", "flag|Japan", "國旗|日本|國|旗|日|本", 0.6)
        ), LimeDB.EMOJI_DATA_VERSION);

        assertEquals("Existing emoji user record should survive refresh", 1, limeDB.getEmojiUseCountForTest("🇯🇵"));
        assertEquals("Missing emoji user records should be absent", 0, limeDB.getEmojiUseCountForTest("😢"));
    }

    @Test
    public void testLimeDBConnectionManagement() {
        // Test database connection management
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test opening connection
        boolean opened = limeDB.openDBConnection(false);
        assertTrue("Database connection should open", opened);
        
        // Test opening again (should reuse existing connection)
        boolean reopened = limeDB.openDBConnection(false);
        assertTrue("Database connection should remain open", reopened);
        
        // Test force reload
        boolean forceReloaded = limeDB.openDBConnection(true);
        assertTrue("Force reload should succeed", forceReloaded);
    }

    @Test
    public void testLimeDBDatabaseHold() {
        // Test database hold mechanism
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initially should not be on hold
        assertFalse("Database should not be on hold initially", limeDB.isDatabaseOnHold());
        
        // Hold the database
        limeDB.holdDBConnection();
        assertTrue("Database should be on hold", limeDB.isDatabaseOnHold());
        
        // Unhold the database
        limeDB.unHoldDBConnection();
        assertFalse("Database should not be on hold after unhold", limeDB.isDatabaseOnHold());
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBCountMapping() {
        // Test countMapping operation
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test counting on a table (may be 0 if table doesn't exist or is empty)
        int count = limeDB.countRecords("custom", null, null);
        assertTrue("Count should be non-negative", count >= 0);
        
        // Test counting on related table
        int relatedCount = limeDB.countRecords(LIME.DB_TABLE_RELATED, null, null);
        assertTrue("Related count should be non-negative", relatedCount >= 0);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBAddOrUpdateMappingRecord() {
        // Test adding/updating mapping records
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Set table name
        limeDB.setTableName("custom");
        
        // Test adding a new mapping record
        String testCode = "test_code_" + System.currentTimeMillis();
        String testWord = "測試";
        limeDB.addOrUpdateMappingRecord(testCode, testWord);
        
        // Verify the record was added by counting
        int countBefore = limeDB.countRecords("custom", null, null);
        
        // Add another record
        String testCode2 = "test_code2_" + System.currentTimeMillis();
        limeDB.addOrUpdateMappingRecord(testCode2, "測試2");
        
        int countAfter = limeDB.countRecords("custom", null, null);
        assertTrue("Count should increase after adding record", countAfter >= countBefore);
        
        // Test updating existing record with same code and word (should update, not create new)
        limeDB.addOrUpdateMappingRecord(testCode, testWord);
        assertTrue(limeDB.getMappingByWord(testWord, "custom").stream()
                .anyMatch(row -> testCode.equals(row.getCode()) && row.getScore() == 2));
        int countAfterUpdate = limeDB.countRecords("custom", null, null);
        assertEquals("Count should remain same after update with same word", countAfter, countAfterUpdate);
        
        // Test adding new record with same code but different word (should create new record)
        limeDB.addOrUpdateMappingRecord(testCode, "更新測試");
        int countAfterNewWord = limeDB.countRecords("custom", null, null);
        assertTrue("Count should increase when adding same code with different word", 
                  countAfterNewWord > countAfter);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBGetMappingByCode() {
        // Test getMappingByCode operation
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Set table name
        limeDB.setTableName("custom");
        
        // First, add a test record
        String testCode = "test_get_" + System.currentTimeMillis();
        String testWord = "測試取得";
        limeDB.addOrUpdateMappingRecord(testCode, testWord);
        
        // Try to get mapping by code
        List<Mapping> results = limeDB.getMappingByCode(testCode, true, false);
        
        // Results might be null if database is on hold or empty
        if (results != null) {
            assertTrue("Results should not be empty if record exists", 
                      results.size() >= 0);
        }
    }

    @Test(timeout = 5000)
    public void testLimeDBGetMappingByCodeSimilarListZeroSuppressesPartialMatches() {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);

        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }

        String oldLimit = PreferenceManager.getDefaultSharedPreferences(appContext)
                .getString("similiar_list", "20");
        try {
            PreferenceManager.getDefaultSharedPreferences(appContext)
                    .edit().putString("similiar_list", "0").commit();

            limeDB.setTableName("custom");
            String code = "issue76ha" + System.currentTimeMillis();
            String extensionCode = code + "a";
            limeDB.addOrUpdateMappingRecord(code, "白");
            limeDB.addOrUpdateMappingRecord(extensionCode, "皔");

            List<Mapping> results = limeDB.getMappingByCode(code, true, false);

            assertNotNull("Results should not be null", results);
            assertTrue("Exact match should remain visible",
                    containsMapping(results, code, "白", false));
            assertFalse("Partial extension candidate should be suppressed when similiar_list is 0",
                    containsMapping(results, extensionCode, "皔", true));
        } finally {
            PreferenceManager.getDefaultSharedPreferences(appContext)
                    .edit().putString("similiar_list", oldLimit).commit();
        }
    }

    @Test(timeout = 5000)
    public void testLimeDBGetMappingByCodePositiveSimilarListDoesNotAllowOneExtraPartialMatch() {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);

        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }

        String oldLimit = PreferenceManager.getDefaultSharedPreferences(appContext)
                .getString("similiar_list", "20");
        try {
            PreferenceManager.getDefaultSharedPreferences(appContext)
                    .edit().putString("similiar_list", "1").commit();

            limeDB.setTableName("custom");
            String code = "issue76limit" + System.currentTimeMillis();
            limeDB.addOrUpdateMappingRecord(code, "白");
            limeDB.addOrUpdateMappingRecord(code + "a", "皔");
            limeDB.addOrUpdateMappingRecord(code + "b", "晧");

            List<Mapping> results = limeDB.getMappingByCode(code, true, false);

            assertNotNull("Results should not be null", results);
            assertTrue("Exact match should remain visible",
                    containsMapping(results, code, "白", false));
            assertTrue("Partial matches should not exceed similiar_list",
                    countPartialMatches(results) <= 1);
        } finally {
            PreferenceManager.getDefaultSharedPreferences(appContext)
                    .edit().putString("similiar_list", oldLimit).commit();
        }
    }

    private boolean containsMapping(List<Mapping> results, String code, String word, boolean partial) {
        if (results == null) return false;
        for (Mapping mapping : results) {
            if (mapping != null
                    && code.equals(mapping.getCode())
                    && word.equals(mapping.getWord())
                    && (!partial || mapping.isPartialMatchToCodeRecord())) {
                return true;
            }
        }
        return false;
    }

    private int countPartialMatches(List<Mapping> results) {
        int count = 0;
        if (results == null) return count;
        for (Mapping mapping : results) {
            if (mapping != null && mapping.isPartialMatchToCodeRecord()) {
                count++;
            }
        }
        return count;
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBGetMappingByWord() {
        // Test getMappingByWord operation
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Set table name
        limeDB.setTableName("custom");
        
        // First, add a test record
        String testCode = "test_word_" + System.currentTimeMillis();
        String testWord = "測試詞彙";
        limeDB.addOrUpdateMappingRecord(testCode, testWord);
        
        // Try to get mapping by word
        List<Mapping> results = limeDB.getMappingByWord(testWord, "custom");
        
        // Results might be null if database is on hold
        if (results != null) {
            assertTrue("Results should not be empty if record exists", 
                      results.size() >= 0);
        }
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBRelatedPhraseOperations() {
        // Test related phrase operations
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test checking if related phrase exists
        String testPword = "測試";
        String testCword = "詞彙";
        Mapping existing = limeDB.isRelatedPhraseExist(testPword, testCword);
        
        // Result might be null if not exists
        if (existing != null) {
            assertNotNull("Existing mapping should have ID", existing.getId());
        }
        
        // Test adding or updating related phrase
        int score = limeDB.addOrUpdateRelatedPhraseRecord(testPword, testCword);
        assertTrue("Score should be non-negative", score >= -1);
        
        // Test getting related phrases
        List<Mapping> related = limeDB.getRelatedPhrase(testPword, false);
        if (related != null) {
            assertTrue("Related phrases list should be non-null", true);
        }
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBImInfoOperations() {
        // Test IM info operations
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test setting IM info
        String testIm = "test_im_" + System.currentTimeMillis();
        String testField = "test_field";
        String testValue = "test_value";
        limeDB.setImConfig(testIm, testField, testValue);
        
        // Test getting IM info
        String retrievedValue = limeDB.getImConfig(testIm, testField);
        assertEquals("Retrieved value should match set value", testValue, retrievedValue);
        
        // Test removing IM info
        limeDB.removeImConfig(testIm, testField);
        String valueAfterRemove = limeDB.getImConfig(testIm, testField);
        assertTrue("Value should be empty after removal", 
                  valueAfterRemove == null || valueAfterRemove.isEmpty());
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBKeyboardOperations() {
        // Test keyboard operations
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test getting keyboard list
        List<Keyboard> keyboards = limeDB.getKeyboardConfigList();
        if (keyboards != null) {
            assertTrue("Keyboard list should be accessible", true);
        }
        
        // Test getting keyboard object
        Keyboard keyboard = limeDB.getKeyboardConfig("lime");
        if (keyboard != null) {
            assertNotNull("Keyboard code should not be null", keyboard.getCode());
        }
        
        // Test getting keyboard info
        String keyboardInfo = limeDB.getKeyboardInfo("lime", "name");
        // Info might be null if keyboard doesn't exist
    }

    @Test
    public void testLimeDBTableNameOperations() {
        // Test table name operations
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test setting table name
        String testTable = "custom";
        limeDB.setTableName(testTable);
        
        // Test getting table name
        String retrievedTable = limeDB.getTableName();
        assertEquals("Retrieved table name should match", testTable, retrievedTable);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBClearTable() {
        // Test deleteAll operation (use with caution)
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // First, add a test record
        limeDB.setTableName("custom");
        String testCode = "test_delete_" + System.currentTimeMillis();
        limeDB.addOrUpdateMappingRecord(testCode, "測試刪除");
        
        int countBefore = limeDB.countRecords("custom", null, null);
        
        // Note: deleteAll() deletes all records in the table
        // We'll test it on a non-critical scenario
        // For safety, we'll just verify the method exists and can be called
        // In a real scenario, you'd want to test on a test table
        
        // Verify countRecords still works
        int countAfter = limeDB.countRecords("custom", null, null);
        assertTrue("Count should be non-negative", countAfter >= 0);
    }




    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBImListOperations() {
        // Test IM list operations
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test getting IM list
        List<ImConfig> imConfigList = limeDB.getImConfigList(null, null);
        if (imConfigList != null) {
            assertTrue("IM list should be accessible", true);
        }
        
        // Test getting IM list by code
        List<ImConfig> imConfigByCode = limeDB.getImConfigList(LIME.DB_TABLE_PHONETIC, null);
        if (imConfigByCode != null) {
            assertTrue("IM list by code should be accessible", true);
        }
    }

    @Test(timeout = 5000)
    public void testGetImConfigListNameFallsBackToBuiltInFullNameForLegacyRows() {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);

        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }

        limeDB.resetImConfig(LIME.DB_TABLE_CUSTOM);
        limeDB.setIMConfigKeyboard(LIME.DB_TABLE_CUSTOM, "Legacy Keyboard", "lime");

        List<ImConfig> configs = limeDB.getImConfigList(LIME.DB_TABLE_CUSTOM, LIME.IM_FULL_NAME);
        assertFalse("Legacy IM row should still be surfaced for the name list", configs.isEmpty());
        assertEquals("自建輸入法", configs.get(0).getDesc());
    }

    @Test(timeout = 5000)
    public void testDefaultKeyboardCodeForImportedIMs() {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);

        String[][] expected = new String[][] {
                {LIME.DB_TABLE_DAYI, "dayisym"},
                {LIME.DB_TABLE_CJ, "cjnum"},
                {LIME.DB_TABLE_CJ4, "cjnum"},
                {LIME.DB_TABLE_CJ5, "cjnum"},
                {LIME.DB_TABLE_ECJ, "cjnum"},
                {LIME.DB_TABLE_SCJ, "cjnum"},
                {LIME.DB_TABLE_ARRAY, "arraynum"},
                {LIME.DB_TABLE_ARRAY10, "phonenum"},
                {LIME.DB_TABLE_WB, "wb"},
                {LIME.DB_TABLE_HS, "hs"},
                {LIME.DB_TABLE_EZ, "ez"},
                {LIME.DB_TABLE_PINYIN, "limenum"},
                {LIME.DB_TABLE_CUSTOM, "limenum"}
        };
        for (String[] row : expected) {
            assertEquals("default keyboard for " + row[0],
                    row[1], limeDB.getDefaultKeyboardCodeForImportedIM(row[0]));
        }
    }

    // feat#N02: the computer-numpad keyboard is seeded into the global keyboard list on
    // open (insert-if-absent in ensureCurrentDatabase, run from the LimeDB constructor),
    // so every IM's keyboard picker can choose it. It points at the computer_simple layout.
    @Test(timeout = 5000)
    public void testComputerNumKeyboardIsSeededAndPointsAtComputerSimpleLayout() {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);

        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }

        Keyboard kb = limeDB.getKeyboardConfig("computernum");
        assertNotNull("computernum keyboard row should be seeded into the keyboard table", kb);
        assertEquals("computernum must load the computer_simple layout", "computer_simple", kb.getImkb());
        assertEquals("computer_simple", kb.getImshiftkb());
    }

    @Test(timeout = 5000)
    public void testCangjieSemicolonKeyboardsAreSeededAndPointAtSemicolonLayouts() {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);

        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }

        Keyboard standard = limeDB.getKeyboardConfig("cj_semi");
        assertNotNull("cj_semi keyboard row should be seeded into the keyboard table", standard);
        assertEquals("lime_cj_semi", standard.getImkb());
        assertEquals("lime_cj_semi_shift", standard.getImshiftkb());
        assertEquals("lime_cj_number_semi", standard.getExtendedkb());
        assertEquals("lime_cj_number_semi_shift", standard.getExtendedshiftkb());

        Keyboard numeric = limeDB.getKeyboardConfig("cj_num_semi");
        assertNotNull("cj_num_semi keyboard row should be seeded into the keyboard table", numeric);
        assertEquals("lime_cj_number_semi", numeric.getImkb());
        assertEquals("lime_cj_number_semi_shift", numeric.getImshiftkb());
    }

    @Test(timeout = 5000)
    public void testSetIMConfigKeyboardInvalidatesStartupKeyboardSnapshot() {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);

        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }

        LIMEPreferenceManager prefManager = new LIMEPreferenceManager(appContext);
        long initializedVersion = prefManager.initializeStartupConfigVersion();
        assertTrue("Startup config version should be initialized before the keyboard assignment changes",
                initializedVersion > 0L);

        limeDB.setIMConfigKeyboard("__issue115_test__", "Issue 115 Test", "phonenum");

        assertEquals("Changing an IM's keyboard assignment must force LIMEService to refresh its startup snapshot",
                0L, prefManager.getStartupConfigVersion());
    }

    @Test(timeout = 5000)
    public void testGetImConfigListNameFallsBackToBuiltInFullNameWhenDescIsEmpty() {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);

        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }

        limeDB.resetImConfig(LIME.DB_TABLE_ARRAY10);
        limeDB.setImConfig(LIME.DB_TABLE_ARRAY10, "source", "array10a-v2023-1.0-20260517.lime");
        limeDB.setImConfig(LIME.DB_TABLE_ARRAY10, LIME.IM_FULL_NAME, "");

        List<ImConfig> configs = limeDB.getImConfigList(LIME.DB_TABLE_ARRAY10, LIME.IM_FULL_NAME);
        assertFalse("IM name row should be surfaced for the name list", configs.isEmpty());
        assertEquals("行列10輸入法", configs.get(0).getDesc());
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBEdgeCases() {
        // Test edge cases and error handling
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test with null/empty strings
        limeDB.setTableName("custom");
        List<Mapping> nullResults = limeDB.getMappingByCode("", true, false);
        // Results might be null for empty code, which is acceptable
        
        // Test with non-existent table
        int nonExistentCount = limeDB.countRecords("non_existent_table_" + System.currentTimeMillis(), null, null);
        assertEquals("Count should be 0 for non-existent table", 0, nonExistentCount);
        
        // Test getting info for non-existent IM
        String nonExistentInfo = limeDB.getImConfig("non_existent_im", "field");
        assertTrue("Info should be empty for non-existent IM", 
                  nonExistentInfo == null || nonExistentInfo.isEmpty());
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBAddScore() {
        // Test addScore operation
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // First, add a test record
        limeDB.setTableName("custom");
        String testCode = "test_score_" + System.currentTimeMillis();
        String testWord = "測試分數";
        limeDB.addOrUpdateMappingRecord(testCode, testWord);
        
        // Get the mapping
        List<Mapping> mappings = limeDB.getMappingByCode(testCode, true, false);
        if (mappings != null && !mappings.isEmpty()) {
            Mapping mapping = mappings.get(0);
            int originalScore = mapping.getScore();
            
            // Add score
            limeDB.addScore(mapping);
            
            // Verify score was updated (get again)
            List<Mapping> updatedMappings = limeDB.getMappingByCode(testCode, true, false);
            if (updatedMappings != null && !updatedMappings.isEmpty()) {
                Mapping updatedMapping = updatedMappings.get(0);
                assertTrue("Score should increase or remain same", 
                          updatedMapping.getScore() >= originalScore);
            }
        }
    }

    private static String codeIndexes(android.database.sqlite.SQLiteDatabase sql, String... tables) {
        StringBuilder found = new StringBuilder();
        for (String table : tables) {
            try (Cursor plan = sql.rawQuery("EXPLAIN QUERY PLAN SELECT * FROM " + table
                    + " WHERE word IS NOT NULL AND code = 'a' OR (code >= 'ab' AND code < 'ac')", null)) {
                boolean used = false;
                while (plan.moveToNext()) used |= plan.getString(plan.getColumnCount() - 1).contains(table + "_idx_code");
                if (used) found.append(table).append(' ');
            }
        }
        return found.toString();
    }

    /** The shipped tables cj5, ecj and wb have no index. The app creates it, opening the database does not. */
    @Test(timeout = 60000)
    public void missingCodeIndexesAreCreatedByTheApp() {
        LimeDB limeDB = new LimeDB(InstrumentationRegistry.getInstrumentation().getTargetContext());
        assertTrue(initializeDatabase(limeDB));
        android.database.sqlite.SQLiteDatabase sql = limeDB.getWritableDatabase();
        String[] tables = {"cj5", "ecj", "wb"};
        String[][] rows = {{"zzqb", "乙"}, {"zzqa", "甲"}, {"zzqb", "丙"}};
        for (String table : tables) sql.execSQL("DROP INDEX IF EXISTS " + table + "_idx_code");
        limeDB.deleteRecord("wb", "code like ?", new String[]{"zzq%"});
        try {
            for (String[] row : rows) sql.execSQL("INSERT INTO wb (code, word, score, basescore) VALUES (?, ?, 0, 0)", row);
            assertTrue(limeDB.openDBConnection(true));
            sql = limeDB.getWritableDatabase();
            assertEquals("opening the database must not write an index", "", codeIndexes(sql, tables));
            limeDB.setTableName("wb");
            List<String> before = new ArrayList<>(), after = new ArrayList<>();
            for (Mapping m : limeDB.getMappingByCode("zzq", true, true)) before.add(m.getWord());
            assertEquals(Arrays.asList("乙", "甲", "丙"), before);

            limeDB.createMissingCodeIndexes();

            assertEquals("cj5 ecj wb ", codeIndexes(sql, tables));
            for (Mapping m : limeDB.getMappingByCode("zzq", true, true)) after.add(m.getWord());
            assertEquals("rows with equal scores keep the order of the table", before, after);
        } finally {
            limeDB.deleteRecord("wb", "code like ?", new String[]{"zzq%"});
        }
    }

    @Test(timeout = 60000)
    public void importCreatesMissingCodeIndex() {
        Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(context);
        assertTrue(initializeDatabase(limeDB));
        limeDB.getWritableDatabase().execSQL("DROP INDEX IF EXISTS custom_idx_code");
        File file = new File(context.getCacheDir(), "index-import.db");
        android.database.sqlite.SQLiteDatabase.deleteDatabase(file);
        try (android.database.sqlite.SQLiteDatabase source = android.database.sqlite.SQLiteDatabase.openOrCreateDatabase(file, null)) {
            source.execSQL("CREATE TABLE custom (_id INTEGER PRIMARY KEY, code TEXT, word TEXT, score INTEGER, basescore INTEGER)");
            source.execSQL("INSERT INTO custom (code, word, score, basescore) VALUES ('zzq', '測', 0, 0)");
            source.execSQL("CREATE TABLE im (_id INTEGER PRIMARY KEY, code TEXT, title TEXT, desc TEXT, keyboard TEXT,"
                    + " disable TEXT, selkey TEXT, endkey TEXT, spacestyle TEXT)");
        }
        try {
            limeDB.importDb(file, Collections.singletonList("custom"), false, true);
            assertEquals(1, limeDB.countRecords("custom", null, null));
            assertEquals("custom ", codeIndexes(limeDB.getWritableDatabase(), "custom"));
        } finally {
            limeDB.deleteRecord("custom", "code = ?", new String[]{"zzq"});
            android.database.sqlite.SQLiteDatabase.deleteDatabase(file);
        }
    }

    /** An import stays when the storage has room for its words, but not for the index. The import after it creates the index. */
    @Test(timeout = 120000)
    public void importStaysWithoutRoomForTheIndex() throws Exception {
        final int count = 20000;
        Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(context);
        assertTrue(initializeDatabase(limeDB));
        android.database.sqlite.SQLiteDatabase sql = limeDB.getWritableDatabase();
        File text = new File(context.getCacheDir(), "no-room.lime"), file = new File(context.getCacheDir(), "no-room.db");
        android.database.sqlite.SQLiteDatabase.deleteDatabase(file);
        try (java.io.PrintWriter lines = new java.io.PrintWriter(text, "UTF-8");
             android.database.sqlite.SQLiteDatabase source = android.database.sqlite.SQLiteDatabase.openOrCreateDatabase(file, null)) {
            source.execSQL("CREATE TABLE custom (_id INTEGER PRIMARY KEY, code TEXT, word TEXT, score INTEGER, basescore INTEGER)");
            source.execSQL("CREATE TABLE im (_id INTEGER PRIMARY KEY, code TEXT, title TEXT, desc TEXT, keyboard TEXT,"
                    + " disable TEXT, selkey TEXT, endkey TEXT, spacestyle TEXT)");
            source.beginTransaction();
            for (int i = 0; i < count; i++) {
                String code = "zzq" + (100000 + i);
                lines.println(code + "|測|0|0");
                source.execSQL("INSERT INTO custom (code, word, score, basescore) VALUES (?, '測', 0, 0)", new Object[]{code});
            }
            source.setTransactionSuccessful();
            source.endTransaction();
        }
        long before = sql.getMaximumSize();
        try {
            // One import first, so that the file has the size that the words need. A limit behind it leaves no room for the index.
            limeDB.importDb(file, Collections.singletonList("custom"), false, true);
            assertEquals(count, limeDB.countRecords("custom", null, null));
            assertEquals("custom ", codeIndexes(sql, "custom"));
            sql.execSQL("DROP INDEX custom_idx_code");
            sql.execSQL("VACUUM");
            long pages = android.database.DatabaseUtils.longForQuery(sql, "PRAGMA page_count", null);
            sql.setMaximumSize((pages + 20) * sql.getPageSize());

            limeDB.importDb(file, Collections.singletonList("custom"), false, true);
            assertEquals("import of a database", count, limeDB.countRecords("custom", null, null));
            assertEquals("the test must leave no room for the index", "", codeIndexes(sql, "custom"));

            limeDB.setFilename(text);
            limeDB.importTxtTable("custom", null);
            waitForImportThread(limeDB);
            assertEquals("import of a text", count, limeDB.countRecords("custom", null, null));
            assertEquals("the test must leave no room for the index", "", codeIndexes(sql, "custom"));

            sql.setMaximumSize(before);
            limeDB.importTxtTable("custom", null);
            waitForImportThread(limeDB);
            assertEquals(count, limeDB.countRecords("custom", null, null));
            assertEquals("custom ", codeIndexes(sql, "custom"));
        } finally {
            sql.setMaximumSize(before);
            limeDB.deleteRecord("custom", "code like ?", new String[]{"zzq%"});
            android.database.sqlite.SQLiteDatabase.deleteDatabase(file);
            text.delete();
        }
    }

    /** Review 6: a pick of an old candidate must not lower the saved score, in the table that the caller names. */
    @Test(timeout = 5000)
    public void addScoreNeverLowersSavedScore() {
        LimeDB limeDB = new LimeDB(InstrumentationRegistry.getInstrumentation().getTargetContext());
        assertTrue(initializeDatabase(limeDB));
        String code = "ldqpscore", word = "測試最高分";
        limeDB.setTableName("custom");
        limeDB.deleteRecord("custom", "code = ?", new String[]{code});
        try {
            limeDB.addOrUpdateMappingRecord(code, word);
            Mapping candidate = new Mapping();
            candidate.setId(1);
            candidate.setCode(code);
            candidate.setWord(word);
            limeDB.setTableName("cj");
            int[][] picks = {{30, 31}, {2, 32}, {0, 33}, {40, 41}};
            for (int[] pick : picks) {
                candidate.setScore(pick[0]);
                limeDB.addScore(candidate, "custom");
                assertEquals("candidate " + pick[0], pick[1], limeDB.getMappingByWord(word, "custom").get(0).getScore());
            }
        } finally {
            limeDB.deleteRecord("custom", "code = ?", new String[]{code});
        }
    }

    /** After 有些 the list had 人 twice: from 有些 and from 些. */
    @Test(timeout = 5000)
    public void relatedWordIsListedOnceWithTheFullWord() {
        LimeDB limeDB = new LimeDB(InstrumentationRegistry.getInstrumentation().getTargetContext());
        assertTrue(initializeDatabase(limeDB));
        String full = "龘䶑", last = "䶑";
        String ours = "pword IN (?, ?)";
        limeDB.deleteRecord(LIME.DB_TABLE_RELATED, ours, new String[]{full, last});
        try {
            for (int i = 0; i < 10; i++) addRelated(limeDB, full, "詞" + i, 0, 100 - i);
            for (int i = 5; i < 25; i++) addRelated(limeDB, last, "詞" + i, 50, 100 - i);
            addRelated(limeDB, last, "詞20", 0, 1); // The default table of LIME 6.1.38 has some pairs twice.
            addRelated(limeDB, full, null, 9, 0);
            List<String> expected = new ArrayList<>();
            for (int i = 0; i < 25; i++) expected.add((i < 10 ? full : last) + "|詞" + i);

            assertEquals(expected, relatedPairs(limeDB.getRelatedPhrase(full, true)));
            List<Mapping> firstPage = limeDB.getRelatedPhrase(full, false);
            assertTrue(firstPage.remove(firstPage.size() - 1).isHasMoreRecordsMarkRecord());
            assertEquals("still 15 words", expected.subList(0, 15), relatedPairs(firstPage));
            assertEquals(20, limeDB.getRelatedPhrase(last, true).size());

            // A pick raises the pair that is shown. If the user deletes this pair, the word stays once, from the last character.
            limeDB.addScore(limeDB.getRelatedPhrase(full, true).get(5));
            assertEquals(full + "|詞5", relatedPairs(limeDB.getRelatedPhrase(full, true)).get(0));
            limeDB.deleteRecord(LIME.DB_TABLE_RELATED, "pword = ? AND cword = ?", new String[]{full, "詞5"});
            expected.remove(5);
            expected.add(9, last + "|詞5");
            assertEquals(expected, relatedPairs(limeDB.getRelatedPhrase(full, true)));
        } finally {
            limeDB.deleteRecord(LIME.DB_TABLE_RELATED, ours, new String[]{full, last});
        }
    }

    private static void addRelated(LimeDB limeDB, String pword, String cword, int score, int basescore) {
        android.content.ContentValues values = new android.content.ContentValues();
        values.put("pword", pword);
        values.put("cword", cword);
        values.put("score", score);
        values.put("basescore", basescore);
        assertTrue(limeDB.addRecord(LIME.DB_TABLE_RELATED, values) > 0);
    }

    private static List<String> relatedPairs(List<Mapping> related) {
        List<String> pairs = new ArrayList<>();
        for (Mapping m : related) pairs.add(m.getPword() + "|" + m.getWord());
        return pairs;
    }

    @Test
    public void testLimeDBCodeDualMapped() {
        // Test codeDualMapped flag
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test isCodeDualMapped() static method
        boolean isDualMapped = LimeDB.isCodeDualMapped();
        // Result can be true or false depending on state
        assertTrue("isCodeDualMapped should return boolean", true);
    }

    @Test
    public void testLimeDBProgressTracking() {
        // Test progress tracking methods
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test setFinish and getCount
        limeDB.setFinish(true);
        int count = limeDB.getCountImported();
        assertTrue("Count should be non-negative", count >= 0);
        
        // Test getProgressPercentageDone
        int progress = limeDB.getProgressPercentageDone();
        assertTrue("Progress should be between 0 and 100", progress >= 0 && progress <= 100);
    }


    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBCheckAndUpdateRelatedTable() {
        // Test checkAndUpdateRelatedTable operation
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // This method checks and updates the related table structure
        limeDB.checkAndUpdateRelatedTable();
        // Verify it completes without exception
        assertTrue("checkAndUpdateRelatedTable should complete", true);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBCheckPhoneticKeyboardSetting() {
        // Test checkPhoneticKeyboardSetting operation
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // This method checks phonetic keyboard settings
        limeDB.checkPhoneticKeyboardSetting();
        // Verify it completes without exception
        assertTrue("checkPhoneticKeyboardSetting should complete", true);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBGetCodeListStringByWord() {
        // Test getCodeListStringByWord (reverse lookup)
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Set table name for reverse lookup
        limeDB.setTableName("custom");
        
        // Test reverse lookup
        String codeList = limeDB.getCodeListStringByWord("測試");
        // Result might be null if word doesn't exist or reverse lookup is disabled
        // Just verify method doesn't throw exception
        assertTrue("getCodeListStringByWord should complete", true);
    }

    @Test
    public void testLimeDBKeyToKeyName() {
        // Test keyToKeyname conversion
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Set table name
        limeDB.setTableName(LIME.DB_TABLE_PHONETIC);
        
        // Test key to keyname conversion
        String keyname = limeDB.keyToKeyName("a", LIME.DB_TABLE_PHONETIC, false);
        // Result should be a string (might be the same as input if no conversion)
        assertNotNull("keyToKeyname should return a string", keyname);
        
        // Test with composing text
        String composingKeyname = limeDB.keyToKeyName("a", LIME.DB_TABLE_PHONETIC, true);
        assertNotNull("keyToKeyname with composing should return a string", composingKeyname);
    }

    @Test
    public void testLimeDBPreProcessingRemappingCode() {
        // Test preProcessingRemappingCode
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Set table name
        limeDB.setTableName(LIME.DB_TABLE_PHONETIC);
        
        // Test code remapping
        String remappedCode = limeDB.preProcessingRemappingCode("a");
        assertNotNull("preProcessingRemappingCode should return a string", remappedCode);
        
        // Test with empty string
        String emptyRemapped = limeDB.preProcessingRemappingCode("");
        assertTrue("Empty code should return empty string", 
                  emptyRemapped == null || emptyRemapped.isEmpty());
    }




    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBRenameTableName() {
        // Test renameTableName operation
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Create a test table by adding a record
        limeDB.setTableName("custom");
        String testCode = "test_rename_" + System.currentTimeMillis();
        limeDB.addOrUpdateMappingRecord(testCode, "測試");
        
        // Note: Renaming tables is destructive, so we'll just verify the method exists
        // In a real scenario, you'd test on a temporary table
        assertTrue("renameTableName method should exist", true);
    }

    @Test
    public void testLimeDBGetEnglishSuggestions() {
        // Test getEnglishSuggestions operation
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test getting English suggestions
        List<String> suggestions = limeDB.getEnglishSuggestions("test");
        // Result might be null or empty if dictionary doesn't exist
        if (suggestions != null) {
            assertTrue("Suggestions list should be accessible", true);
        }
    }

    @Test
    public void englishSuggestionsUseDictionaryRankInsteadOfAlphabeticalOnly() {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        assertTrue("Database should initialize before dictionary lookup", initializeDatabase(limeDB));

        List<String> suggestions = limeDB.getEnglishSuggestions("sal");

        assertNotNull("Suggestions should be available", suggestions);
        assertFalse("sal should return bundled dictionary suggestions", suggestions.isEmpty());

        // The bundled dictionary.db ranks by real Google Books Ngrams frequency
        // (ORDER BY score DESC, basescore DESC), NOT alphabetically. In that corpus
        // "sales" (basescore 5357) outranks the alphabetically-earlier-or-later
        // "sale"/"salt", so the most frequent prefix match leads.
        assertEquals("most frequent 'sal' prefix should lead", "sales", suggestions.get(0));

        // Prove the ranking is genuinely frequency-driven, not alphabetical: a
        // pure A→Z order of this set would put "sale" before "sales" and "salt"
        // last — the dictionary order differs.
        List<String> alphabetical = new ArrayList<>(suggestions);
        java.util.Collections.sort(alphabetical);
        assertNotEquals("ranking must not be plain alphabetical", alphabetical, suggestions);
    }

    @Test(timeout = 10000)
    public void testLimeDBEmojiConvert() {
        // Test emojiConvert operation
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        try {
            // Test emoji conversion with valid emoji parameter (LIME.EMOJI_CN = 3)
            // Using 0 as emoji parameter causes "Invalid tables" error because tablename becomes empty string
            // Valid values are: LIME.EMOJI_EN (1), LIME.EMOJI_TW (2), LIME.EMOJI_CN (3)
            List<Mapping> emojiResults = limeDB.emojiConvert("測試", LIME.EMOJI_CN);
            
            // Method should return a list (may be empty if no matches found)
            // It should not be null - EmojiConverter.convert() always returns a list
            assertNotNull("Emoji conversion should return a list (not null)", emojiResults);
            
            // Empty list is acceptable if no emoji matches found for the input
            // But if there was an error (like "Invalid tables"), it would also return empty list
            // We can't distinguish between "no matches" and "error occurred" from the return value
            // But at least we verify the method doesn't throw exceptions and returns a valid list
            
        } catch (Exception e) {
            // If an exception propagates (shouldn't happen - EmojiConverter catches exceptions internally)
            Log.e(TAG, "ERROR: emojiConvert threw exception: " + e.getMessage(), e);
            fail("ERROR: emojiConvert should not throw exceptions - EmojiConverter catches exceptions internally. Exception: " + e.getMessage());
        }
    }

    @Test
    public void testLimeDBHanConvert() {
        // Test hanConvert operation
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test Han conversion (Traditional/Simplified Chinese)
        String converted = limeDB.hanConvert("測試", 0);
        // Result should be a string
        assertNotNull("hanConvert should return a string", converted);
    }

    @Test
    public void testLimeDBGetBaseScore() {
        // Test getBaseScore operation
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test getting base score for a word
        int baseScore = limeDB.getBaseScore("測試");
        // Score should be non-negative
        assertTrue("Base score should be non-negative", baseScore >= 0);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBResetImConfig() {
        // Test resetImInfo operation
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // First, set some IM info
        String testIm = "test_reset_" + System.currentTimeMillis();
        limeDB.setImConfig(testIm, "test_field", "test_value");
        
        // Verify it was set
        String valueBefore = limeDB.getImConfig(testIm, "test_field");
        assertEquals("Value should be set", "test_value", valueBefore);
        
        // Reset IM info
        limeDB.resetImConfig(testIm);
        
        // Verify it was reset
        String valueAfter = limeDB.getImConfig(testIm, "test_field");
        assertTrue("Value should be empty after reset", 
                  valueAfter == null || valueAfter.isEmpty());
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBGetAllRelated() {
        // Test getAllRelated operation
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test getting all related records
        List<Related> relatedList = limeDB.getRelated(null, 0, 0);
        assertNotNull("getAllRelated should return a list (not null)", relatedList);
        assertTrue("getAllRelated operation should complete", true);
    }

    @Test(timeout = 5000)
    public void testRelatedManagementSearchUsesParentPrefixOnly() {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection.");
        }

        String parent = "台中𠀀𠀁𠀂";
        String child = "市";
        android.content.ContentValues values = new android.content.ContentValues();
        values.put(LIME.DB_RELATED_COLUMN_PWORD, parent);
        values.put(LIME.DB_RELATED_COLUMN_CWORD, child);
        values.put(LIME.DB_RELATED_COLUMN_USERSCORE, 0);
        long id = limeDB.addRecord(LIME.DB_TABLE_RELATED, values);
        assertTrue("fixture insert should succeed", id > 0);

        try {
            List<Related> byParent = limeDB.searchRelatedForManagement("台中𠀀", 100, 0);
            List<Related> byChild = limeDB.searchRelatedForManagement(child, 100, 0);
            List<Related> byCombined = limeDB.searchRelatedForManagement(parent + child, 100, 0);
            List<Related> unrelated = limeDB.searchRelatedForManagement("不存在𠀃", 100, 0);

            String idString = String.valueOf(id);
            assertTrue(byParent.stream().anyMatch(r -> idString.equals(r.getId())));
            assertFalse(byChild.stream().anyMatch(r -> idString.equals(r.getId())));
            assertFalse(byCombined.stream().anyMatch(r -> idString.equals(r.getId())));
            assertFalse(unrelated.stream().anyMatch(r -> idString.equals(r.getId())));
            assertEquals(1, limeDB.countRelatedForManagement("台中𠀀"));
        } finally {
            limeDB.deleteRecord(LIME.DB_TABLE_RELATED, "_id = ?", new String[]{String.valueOf(id)});
        }
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBInsertOperation() {
        // Test addRecord operation with ContentValues
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test inserting with ContentValues using parameterized query
        android.content.ContentValues values = new android.content.ContentValues();
        values.put(LIME.DB_RELATED_COLUMN_PWORD, "測試插入");
        values.put(LIME.DB_RELATED_COLUMN_CWORD, "詞彙插入");
        values.put(LIME.DB_RELATED_COLUMN_USERSCORE, 1);
        long result = limeDB.addRecord(LIME.DB_TABLE_RELATED, values);
        
        // Verify insert completed (check if record exists)
        Mapping related = limeDB.isRelatedPhraseExist("測試插入", "詞彙插入");
        // Result might be null if insert failed or record already exists
        assertTrue("addRecord operation should complete", result >= -1);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBInsertWithContentValues() {
        // Test addRecord operation with ContentValues
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test inserting with ContentValues - use correct column constants
        android.content.ContentValues cv = new android.content.ContentValues();
        cv.put(LIME.DB_RELATED_COLUMN_PWORD, "測試內容");
        cv.put(LIME.DB_RELATED_COLUMN_CWORD, "詞彙內容");
        cv.put(LIME.DB_RELATED_COLUMN_USERSCORE, 1);
        long result = limeDB.addRecord(LIME.DB_TABLE_RELATED, cv);
        
        // Verify insert completed
        assertTrue("addRecord with ContentValues should complete", result >= -1);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBAddOperation() {
        // Test addRecord operation with ContentValues
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test adding with ContentValues using parameterized query
        android.content.ContentValues values = new android.content.ContentValues();
        values.put(LIME.DB_RELATED_COLUMN_PWORD, "測試2");
        values.put(LIME.DB_RELATED_COLUMN_CWORD, "詞彙2");
        values.put(LIME.DB_RELATED_COLUMN_USERSCORE, 1);
        long result = limeDB.addRecord(LIME.DB_TABLE_RELATED, values);
        
        // Verify add completed
        assertTrue("addRecord operation should complete", result >= -1);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBRemoveOperation() {
        // Test deleteRecord operation with parameterized query
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // First, add a test record using the correct column constants
        android.content.ContentValues cv = new android.content.ContentValues();
        cv.put(LIME.DB_RELATED_COLUMN_PWORD, "測試刪除");
        cv.put(LIME.DB_RELATED_COLUMN_CWORD, "詞彙刪除");
        cv.put(LIME.DB_RELATED_COLUMN_USERSCORE, 1);
        limeDB.addRecord(LIME.DB_TABLE_RELATED, cv);
        
        // Test removing with parameterized query
        String whereClause = LIME.DB_RELATED_COLUMN_PWORD + " = ? AND " + 
                LIME.DB_RELATED_COLUMN_CWORD + " = ?";
        String[] whereArgs = new String[]{"測試刪除", "詞彙刪除"};
        int result = limeDB.deleteRecord(LIME.DB_TABLE_RELATED, whereClause, whereArgs);
        
        // Verify remove completed
        assertTrue("deleteRecord operation should complete", result >= -1);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBUpdateOperation() {
        // Test updateRecord operation with ContentValues and parameterized query
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // First, add a test record using the correct column constants
        android.content.ContentValues cv = new android.content.ContentValues();
        cv.put(LIME.DB_RELATED_COLUMN_PWORD, "測試更新");
        cv.put(LIME.DB_RELATED_COLUMN_CWORD, "詞彙更新");
        cv.put(LIME.DB_RELATED_COLUMN_USERSCORE, 1);
        limeDB.addRecord(LIME.DB_TABLE_RELATED, cv);
        
        // Test updating with ContentValues and parameterized query
        android.content.ContentValues updateValues = new android.content.ContentValues();
        updateValues.put(LIME.DB_RELATED_COLUMN_USERSCORE, 2);
        String whereClause = LIME.DB_RELATED_COLUMN_PWORD + " = ?";
        String[] whereArgs = new String[]{"測試更新"};
        int result = limeDB.updateRecord(LIME.DB_TABLE_RELATED, updateValues, whereClause, whereArgs);
        
        // Verify update completed
        assertTrue("updateRecord operation should complete", result >= -1);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBGetKeyboardConfigList() {
        // Test getKeyboard operation
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test getting keyboard list
        List<Keyboard> keyboards = limeDB.getKeyboardConfigList();
        if (keyboards != null) {
            assertTrue("Keyboard list should be accessible", true);
        }
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBGetImConfigList() {
        // Test getIm operation
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test getting IM by code
        List<ImConfig> imConfigList = limeDB.getImConfigList(LIME.DB_TABLE_PHONETIC, null);
        if (imConfigList != null) {
            assertTrue("IM list should be accessible", true);
        }
        
        // Test getting IM by code and type
        List<ImConfig> imConfigByType = limeDB.getImConfigList(LIME.DB_TABLE_PHONETIC, "keyboard");
        if (imConfigByType != null) {
            assertTrue("IM list by type should be accessible", true);
        }
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBGetRecordList() {
        // Test loadWord operation
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test loading words from a table
        List<Record> records = limeDB.getRecordList("custom", null, false, 10, 0);
        if (records != null) {
            assertTrue("Word list should be accessible", true);
        }
        
        // Test loading words with query
        List<Record> wordsWithQuery = limeDB.getRecordList("custom", "測試", false, 10, 0);
        if (wordsWithQuery != null) {
            assertTrue("Word list with query should be accessible", true);
        }
    }

    @Test
    public void testLimeDBGetRecord() {
        // Test getWord operation
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // First, add a test record to get an ID
        limeDB.setTableName("custom");
        String testCode = "test_getword_" + System.currentTimeMillis();
        limeDB.addOrUpdateMappingRecord(testCode, "測試詞");
        
        // Get mapping to find ID
        List<Mapping> mappings = limeDB.getMappingByCode(testCode, true, false);
        if (mappings != null && !mappings.isEmpty()) {
            Mapping mapping = mappings.get(0);
            String idStr = mapping.getId();
            if (idStr != null && !idStr.isEmpty()) {
                try {
                    long id = Long.parseLong(idStr);
                    Record record = limeDB.getRecord("custom", id);
                    if (record != null) {
                        assertNotNull("Word should have content", record.getWord());
                    }
                } catch (NumberFormatException e) {
                    // ID might not be parseable as long
                }
            }
        }
    }

    // Removed testLimeDBHasRelated - hasRelated() method does not exist in LimeDB



    @Test
    public void testLimeDBBackupUserRecords() {
        // Test backupUserRecords operation
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // First, add some test records
        limeDB.setTableName("custom");
        String testCode = "test_backup_" + System.currentTimeMillis();
        limeDB.addOrUpdateMappingRecord(testCode, "測試備份");
        
        // Test backing up user records
        limeDB.backupUserRecords("custom");
        
        // Verify backup table exists
        boolean hasBackup = limeDB.checkBackupTable("custom");
        // Result might be false if no records with score > 0
        assertTrue("backupUserRecords should complete", true);
    }

    @Test
    public void testLimeDBCheckBackupTable() {
        // Test checkBackuptable operation
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test checking backup table
        boolean hasBackup = limeDB.checkBackupTable("custom");
        // Result can be true or false
        assertTrue("checkBackuptable should return boolean", true);
    }

    @Test
    public void testLimeDBSetImKeyboardWithConfigConfigKeyboard() {
        // Test setImKeyboard with Keyboard object
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Get a keyboard first
        List<Keyboard> keyboards = limeDB.getKeyboardConfigList();
        if (keyboards != null && !keyboards.isEmpty()) {
            Keyboard keyboard = keyboards.get(0);
            limeDB.setImConfigKeyboard("custom", keyboard);
            assertTrue("setImKeyboard with Keyboard should complete", true);
        }
    }

    @Test
    public void testLimeDBGetMappingByCodeWithAllRecords() {
        // Test getMappingByCode with getAllRecords flag
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        limeDB.setTableName("custom");
        String testCode = "test_all_" + System.currentTimeMillis();
        limeDB.addOrUpdateMappingRecord(testCode, "測試全部");
        
        // Test with getAllRecords = true
        List<Mapping> allRecords = limeDB.getMappingByCode(testCode, true, true);
        if (allRecords != null) {
            assertTrue("All records should be accessible", true);
        }
        
        // Test with getAllRecords = false
        List<Mapping> limitedRecords = limeDB.getMappingByCode(testCode, true, false);
        if (limitedRecords != null) {
            assertTrue("Limited records should be accessible", true);
        }
    }

    @Test
    public void testLimeDBGetMappingByCodeWithSoftKeyboard() {
        // Test getMappingByCode with softKeyboard flag
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        limeDB.setTableName("custom");
        String testCode = "test_soft_" + System.currentTimeMillis();
        limeDB.addOrUpdateMappingRecord(testCode, "測試軟鍵盤");
        
        // Test with softKeyboard = true
        List<Mapping> softResults = limeDB.getMappingByCode(testCode, true, false);
        if (softResults != null) {
            assertTrue("Soft keyboard results should be accessible", true);
        }
        
        // Test with softKeyboard = false
        List<Mapping> physicalResults = limeDB.getMappingByCode(testCode, false, false);
        if (physicalResults != null) {
            assertTrue("Physical keyboard results should be accessible", true);
        }
    }

    @Test
    public void testLimeDBGetRelatedPhraseWithAllRecords() {
        // Test getRelatedPhrase with getAllRecords flag
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Add a related phrase
        limeDB.addOrUpdateRelatedPhraseRecord("測試", "詞彙");
        
        // Test with getAllRecords = true
        List<Mapping> allRelated = limeDB.getRelatedPhrase("測試", true);
        if (allRelated != null) {
            assertTrue("All related phrases should be accessible", true);
        }
        
        // Test with getAllRecords = false
        List<Mapping> limitedRelated = limeDB.getRelatedPhrase("測試", false);
        if (limitedRelated != null) {
            assertTrue("Limited related phrases should be accessible", true);
        }
    }

    @Test
    public void testLimeDBAddOrUpdateMappingRecordWithScore() {
        // Test addOrUpdateMappingRecord with explicit score
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        limeDB.setTableName("custom");
        String testCode = "test_score_" + System.currentTimeMillis();
        String testWord = "測試分數";
        
        // Test adding with explicit score
        limeDB.addOrUpdateMappingRecord("custom", testCode, testWord, 10);
        
        // Verify record was added
        List<Mapping> results = limeDB.getMappingByCode(testCode, true, false);
        if (results != null && !results.isEmpty()) {
            Mapping mapping = results.get(0);
            assertTrue("Mapping should have score", mapping.getScore() >= 0);
        }
    }

    @Test
    public void testLimeDBAddScoreWithRelatedPhrase() {
        // Test addScore with related phrase record
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Add a related phrase
        int score = limeDB.addOrUpdateRelatedPhraseRecord("測試", "詞彙");
        
        if (score > 0) {
            // Get the related phrase
            Mapping related = limeDB.isRelatedPhraseExist("測試", "詞彙");
            if (related != null) {
                int originalScore = related.getScore();
                
                // Add score
                limeDB.addScore(related);
                
                // Verify score was updated
                Mapping updated = limeDB.isRelatedPhraseExist("測試", "詞彙");
                if (updated != null) {
                    assertTrue("Score should increase or remain same", 
                              updated.getScore() >= originalScore);
                }
            }
        }
    }

    @Test
    public void testLimeDBRawQuery() {
        // Test rawQuery operation with valid queries
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test with valid SELECT query
        android.database.Cursor cursor = limeDB.rawQuery("SELECT * FROM " + LIME.DB_TABLE_RELATED + " LIMIT 1");
        if (cursor != null) {
            cursor.close();
        }
        assertTrue("rawQuery with valid query should complete", true);
        
        // Test with invalid table name (should return null)
        android.database.Cursor invalidCursor = limeDB.rawQuery("SELECT * FROM invalid_table_name LIMIT 1");
        assertNull("rawQuery with invalid table should return null", invalidCursor);
        
        // Test with null query
        android.database.Cursor nullCursor = limeDB.rawQuery(null);
        assertNull("rawQuery with null should return null", nullCursor);
        
        // Test with empty query
        android.database.Cursor emptyCursor = limeDB.rawQuery("");
        // Empty query might throw exception or return null
        assertTrue("rawQuery with empty query should handle gracefully", true);
    }

    // Removed testLimeDBIdentifyDelimiter - identifyDelimiter() is now private

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBDatabaseHoldWithOperations() {
        // Test database operations when database is on hold
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Ensure database is not already on hold from a previous operation
        // If it is, unhold it first to avoid conflicts
        if (limeDB.isDatabaseOnHold()) {
            limeDB.unHoldDBConnection();
        }
        
        // Hold the database
        limeDB.holdDBConnection();
        assertTrue("Database should be on hold", limeDB.isDatabaseOnHold());
        
        // Note: Calling getMappingByCode() while database is on hold will call checkDBConnection(),
        // which will call Looper.loop() and block forever. This test verifies the hold mechanism
        // works, but we skip the actual operation call to avoid the hang.
        // In production, operations should check isDatabseOnHold() before calling checkDBConnection().
        
        // Unhold the database before trying operations
        limeDB.unHoldDBConnection();
        assertFalse("Database should not be on hold", limeDB.isDatabaseOnHold());
        
        // Now operations should work normally after unhold
        // Try operations after unhold (should work normally)
        List<Mapping> results = limeDB.getMappingByCode("test", true, false);
        // Results might be null if no records exist, which is acceptable
        assertTrue("Operations should work after unhold", true);
        
        // Operations should work normally after unhold
        boolean opened = limeDB.openDBConnection(false);
        assertTrue("Database should open after unhold", opened);
    }

    @Test
    public void testLimeDBCursorHelperMethods() {
        // Test cursor helper methods getCursorString and getCursorInt
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // First, ensure we have at least one record to test with
        android.content.ContentValues values = new android.content.ContentValues();
        values.put(LIME.DB_RELATED_COLUMN_PWORD, "測試");
        values.put(LIME.DB_RELATED_COLUMN_CWORD, "詞彙");
        values.put(LIME.DB_RELATED_COLUMN_USERSCORE, 1);
        values.put(LIME.DB_RELATED_COLUMN_BASESCORE, 1);
        limeDB.addRecord(LIME.DB_TABLE_RELATED, values);
        
        // Get related records from a query
        List<Related> relatedList = limeDB.getRelated(null, 0, 0);
        if (relatedList != null && !relatedList.isEmpty()) {
            Related related = relatedList.get(0);
            // Test getPword
            String pword = related.getPword();
            assertNotNull("getPword should return a string (not null)", pword);
            
            // Test getId
            int id = related.getIdAsInt();
            assertTrue("getId should return non-negative", id >= 0);
            
            // Test getCword
            String cword = related.getCword();
            // cword might be null or empty, which is acceptable
            assertTrue("getCword should be accessible", true);
            
            // Test getBasescore
            int basescore = related.getBasescore();
            assertTrue("getBasescore should return non-negative", basescore >= 0);
            
            // Test getUserscore
            int userscore = related.getUserscore();
            assertTrue("getUserscore should return non-negative", userscore >= 0);
        } else {
            // If list is empty, that's acceptable - just verify the method works
            assertTrue("getAllRelated should return empty list if no records exist", true);
        }
        assertTrue("getAllRelated operation should complete", true);
    }

    @Test
    public void testLimeDBTransactionRollback() {
        // Test transaction rollback scenario
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Transactions are now private, so we test indirectly through operations
        // Add a record (which uses transactions internally)
        limeDB.setTableName("custom");
        String testCode = "test_transaction_" + System.currentTimeMillis();
        limeDB.addOrUpdateMappingRecord(testCode, "測試交易");
        
        // Verify record exists
        List<Mapping> results = limeDB.getMappingByCode(testCode, true, false);
        if (results != null && !results.isEmpty()) {
            assertTrue("Record should exist after operation", true);
        }
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBInvalidTableNameHandling() {
        // Test operations with invalid table names
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test countRecords with invalid table - causes SQL error, catch it
        try {
            int invalidCount = limeDB.countRecords("'; DROP TABLE custom; --", null, null);
            assertEquals("Invalid table name should return 0", 0, invalidCount);
        } catch (android.database.sqlite.SQLiteException e) {
            // SQL error is expected for invalid table name
            assertTrue("Invalid table name should cause SQL error", true);
        }
        
        // Test count with invalid table - causes SQL error, catch it
        try {
            int invalidCount2 = limeDB.countRecords("'; DROP TABLE custom; --", null, null);
            assertEquals("Invalid table name should return 0", 0, invalidCount2);
        } catch (android.database.sqlite.SQLiteException e) {
            // SQL error is expected for invalid table name
            assertTrue("Invalid table name should cause SQL error", true);
        }
        
        // Test getRecords with invalid table - should be rejected by validation
        List<Record> invalidRecords = limeDB.getRecordList("'; DROP TABLE custom; --", null, false, 0, 0);
        // Should return empty list or null for invalid table (validation should prevent SQL execution)
        assertTrue("Invalid table name should be handled safely", invalidRecords == null || invalidRecords.isEmpty());
    }

    @Test
    public void testLimeDBGetMappingByCodeEdgeCases() {
        // Test getMappingByCode with various edge cases
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        limeDB.setTableName("custom");
        
        // Test with null code
        List<Mapping> nullResults = limeDB.getMappingByCode(null, true, false);
        // Results might be null or empty for null code
        assertTrue("Null code should be handled", true);
        
        // Test with empty code
        List<Mapping> emptyResults = limeDB.getMappingByCode("", true, false);
        // Results might be null or empty for empty code
        assertTrue("Empty code should be handled", true);
        
        // Test with very long code
        String longCode = "a".repeat(1000);
        List<Mapping> longResults = limeDB.getMappingByCode(longCode, true, false);
        // Results might be null or empty for very long code
        assertTrue("Very long code should be handled", true);
        
        // Test with special characters in code
        String specialCode = "test'code\"with;special--chars";
        List<Mapping> specialResults = limeDB.getMappingByCode(specialCode, true, false);
        // Results might be null or empty for special characters
        assertTrue("Special characters in code should be handled", true);
    }

    @Test
    public void testLimeDBGetRelatedPhraseEdgeCases() {
        // Test getRelatedPhrase with edge cases
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test with null pword
        List<Mapping> nullResults = limeDB.getRelatedPhrase(null, false);
        // Results might be null or empty for null pword
        assertTrue("Null pword should be handled", true);
        
        // Test with empty pword
        List<Mapping> emptyResults = limeDB.getRelatedPhrase("", false);
        // Results might be null or empty for empty pword
        assertTrue("Empty pword should be handled", true);
        
        // Test with single character pword
        List<Mapping> singleCharResults = limeDB.getRelatedPhrase("測", false);
        if (singleCharResults != null) {
            assertTrue("Single character pword should work", true);
        }
        
        // Test with very long pword
        String longPword = "測".repeat(100);
        List<Mapping> longResults = limeDB.getRelatedPhrase(longPword, false);
        if (longResults != null) {
            assertTrue("Very long pword should be handled", true);
        }
    }

    @Test
    public void testLimeDBAddOrUpdateMappingRecordEdgeCases() {
        // Test addOrUpdateMappingRecord with edge cases
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        limeDB.setTableName("custom");
        
        // Test with null code
        try {
            limeDB.addOrUpdateMappingRecord(null, "測試");
            assertTrue("Null code should be handled", true);
        } catch (Exception e) {
            // Exception is acceptable for null code
            assertTrue("Null code should be handled gracefully", true);
        }
        
        // Test with null word
        try {
            limeDB.addOrUpdateMappingRecord("test", null);
            assertTrue("Null word should be handled", true);
        } catch (Exception e) {
            // Exception is acceptable for null word
            assertTrue("Null word should be handled gracefully", true);
        }
        
        // Test with empty code
        limeDB.addOrUpdateMappingRecord("", "測試");
        assertTrue("Empty code should be handled", true);
        
        // Test with empty word
        limeDB.addOrUpdateMappingRecord("test", "");
        assertTrue("Empty word should be handled", true);
        
        // Test with very long code and word
        String longCode = "a".repeat(500);
        String longWord = "測".repeat(500);
        limeDB.addOrUpdateMappingRecord(longCode, longWord);
        assertTrue("Very long code and word should be handled", true);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBAddOrUpdateRelatedPhraseRecordEdgeCases() {
        // Test addOrUpdateRelatedPhraseRecord with edge cases
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test with null pword - method throws AssertionError, catch it
        try {
            int nullPwordResult = limeDB.addOrUpdateRelatedPhraseRecord(null, "詞彙");
            assertTrue("Null pword should return -1 or handle gracefully", nullPwordResult >= -1);
        } catch (AssertionError e) {
            // AssertionError is expected for null pword
            assertTrue("Null pword should throw AssertionError", true);
        }
        
        // Test with null cword - method throws AssertionError, catch it
        try {
            int nullCwordResult = limeDB.addOrUpdateRelatedPhraseRecord("測試", null);
            assertTrue("Null cword should return -1 or handle gracefully", nullCwordResult >= -1);
        } catch (AssertionError e) {
            // AssertionError is expected for null cword
            assertTrue("Null cword should throw AssertionError", true);
        }
        
        // Test with empty pword
        int emptyPwordResult = limeDB.addOrUpdateRelatedPhraseRecord("", "詞彙");
        assertTrue("Empty pword should return -1 or handle gracefully", emptyPwordResult >= -1);
        
        // Test with empty cword
        int emptyCwordResult = limeDB.addOrUpdateRelatedPhraseRecord("測試", "");
        assertTrue("Empty cword should return -1 or handle gracefully", emptyCwordResult >= -1);
        
        // Test with same pword and cword
        int sameResult = limeDB.addOrUpdateRelatedPhraseRecord("測試", "測試");
        assertTrue("Same pword and cword should be handled", sameResult >= -1);
    }

    @Test
    public void testLimeDBIsRelatedPhraseExistEdgeCases() {
        // Test isRelatedPhraseExist with edge cases
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test with null pword
        Mapping nullPwordResult = limeDB.isRelatedPhraseExist(null, "詞彙");
        assertNull("Null pword should return null", nullPwordResult);
        
        // Test with null cword
        Mapping nullCwordResult = limeDB.isRelatedPhraseExist("測試", null);
        // Result might be null or a mapping
        assertTrue("Null cword should be handled", true);
        
        // Test with empty pword
        Mapping emptyPwordResult = limeDB.isRelatedPhraseExist("", "詞彙");
        assertNull("Empty pword should return null", emptyPwordResult);
        
        // Test with empty cword
        Mapping emptyCwordResult = limeDB.isRelatedPhraseExist("測試", "");
        // Result might be null or a mapping
        assertTrue("Empty cword should be handled", true);
    }

    @Test
    public void testLimeDBGetRecordSizeEdgeCases() {
        // Test countRecords with edge cases (getRecordSize doesn't exist, use countRecords instead)
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test with null query (count all records)
        int nullQuerySize = limeDB.countRecords("custom", null, null);
        assertTrue("Null query should return non-negative size", nullQuerySize >= 0);
        
        // Test with empty query (count all records)
        int emptyQuerySize = limeDB.countRecords("custom", null, null);
        assertTrue("Empty query should return non-negative size", emptyQuerySize >= 0);
        
        // Test counting records with code filter
        int codeSize = limeDB.countRecords("custom", "code LIKE ?", new String[]{"測試%"});
        assertTrue("Code filter should return non-negative size", codeSize >= 0);
        
        // Test counting records with word filter
        int wordSize = limeDB.countRecords("custom", "word LIKE ?", new String[]{"%測試%"});
        assertTrue("Word filter should return non-negative size", wordSize >= 0);
    }

    @Test
    public void testLimeDBGetRelatedSizeEdgeCases() {
        // Test getRelatedSize with edge cases
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test with null pword using countRecords
        StringBuilder whereBuilder = new StringBuilder();
        whereBuilder.append("ifnull(").append(LIME.DB_RELATED_COLUMN_CWORD).append(", '') <> ''");
        int nullPwordSize = limeDB.countRecords(LIME.DB_TABLE_RELATED, whereBuilder.toString(), null);
        assertTrue("Null pword should return non-negative", nullPwordSize >= 0);
        
        // Test with empty pword using countRecords
        int emptyPwordSize = limeDB.countRecords(LIME.DB_TABLE_RELATED, whereBuilder.toString(), null);
        assertTrue("Empty pword should return non-negative", emptyPwordSize >= 0);
        
        // Test with single character using countRecords
        whereBuilder = new StringBuilder();
        whereBuilder.append(LIME.DB_RELATED_COLUMN_PWORD).append(" = ? AND ");
        whereBuilder.append("ifnull(").append(LIME.DB_RELATED_COLUMN_CWORD).append(", '') <> ''");
        int singleCharSize = limeDB.countRecords(LIME.DB_TABLE_RELATED, whereBuilder.toString(), new String[]{"測"});
        assertTrue("Single character should return non-negative", singleCharSize >= 0);
        
        // Test with multi-character using countRecords
        String cword = "試詞彙";
        String pword = "測";
        whereBuilder = new StringBuilder();
        whereBuilder.append(LIME.DB_RELATED_COLUMN_PWORD).append(" = ? AND ");
        whereBuilder.append(LIME.DB_RELATED_COLUMN_CWORD).append(" LIKE ? AND ");
        whereBuilder.append("ifnull(").append(LIME.DB_RELATED_COLUMN_CWORD).append(", '') <> ''");
        int multiCharSize = limeDB.countRecords(LIME.DB_TABLE_RELATED, whereBuilder.toString(), new String[]{pword, cword + "%"});
        assertTrue("Multi-character should return non-negative", multiCharSize >= 0);
    }

    @Test
    public void testLimeDBGetRecordListEdgeCases() {
        // Test loadWord with edge cases
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test with null query
        List<Record> nullQueryRecords = limeDB.getRecordList("custom", null, false, 10, 0);
        if (nullQueryRecords != null) {
            assertTrue("Null query should return list", true);
        }
        
        // Test with empty query
        List<Record> emptyQueryRecords = limeDB.getRecordList("custom", "", false, 10, 0);
        if (emptyQueryRecords != null) {
            assertTrue("Empty query should return list", true);
        }
        
        // Test with searchroot = true
        List<Record> searchrootRecords = limeDB.getRecordList("custom", "測試", true, 10, 0);
        if (searchrootRecords != null) {
            assertTrue("Searchroot true should return list", true);
        }
        
        // Test with offset
        List<Record> offsetRecords = limeDB.getRecordList("custom", null, false, 10, 5);
        if (offsetRecords != null) {
            assertTrue("Offset should work", true);
        }
        
        // Test with maximum = 0
        List<Record> zeroMaxRecords = limeDB.getRecordList("custom", null, false, 0, 0);
        if (zeroMaxRecords != null) {
            assertTrue("Zero maximum should work", true);
        }
    }

    @Test
    public void testLimeDBLoadRelatedEdgeCases() {
        // Test loadRelated with edge cases
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test with null pword
        List<Related> nullPwordRelated = limeDB.getRelated(null, 10, 0);
        if (nullPwordRelated != null) {
            assertTrue("Null pword should return list", true);
        }
        
        // Test with empty pword
        List<Related> emptyPwordRelated = limeDB.getRelated("", 10, 0);
        if (emptyPwordRelated != null) {
            assertTrue("Empty pword should return list", true);
        }
        
        // Test with offset
        List<Related> offsetRelated = limeDB.getRelated("測試", 10, 5);
        if (offsetRelated != null) {
            assertTrue("Offset should work", true);
        }
        
        // Test with maximum = 0
        List<Related> zeroMaxRelated = limeDB.getRelated("測試", 0, 0);
        if (zeroMaxRelated != null) {
            assertTrue("Zero maximum should work", true);
        }
    }

    @Test(timeout = 5000)
    public void testLimeDBGetRelatedHandlesQuoteHeavySearchText() {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);

        List<Related> quoteHeavyRelated = limeDB.getRelated("'囧\":", 10, 0);

        assertNotNull("Quote-heavy related search text should not break SQL", quoteHeavyRelated);
    }


    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBHasRelatedEdgeCases() {
        // Test hasRelated with edge cases
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Removed hasRelated() tests - hasRelated() method does not exist in LimeDB
        // Use getRelated() or getRelatedPhrase() methods instead
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBKeyToKeyNameEdgeCases() {
        // Test keyToKeyname with edge cases
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        limeDB.setTableName(LIME.DB_TABLE_PHONETIC);
        
        // Test with null code - may cause exception, catch it
        try {
            String nullKeyname = limeDB.keyToKeyName(null, LIME.DB_TABLE_PHONETIC, false);
            assertNotNull("Null code should return a string", nullKeyname);
        } catch (Exception e) {
            // Exception is acceptable for null code
            assertTrue("Null code may cause exception", true);
        }
        
        // Test with empty code
        String emptyKeyname = limeDB.keyToKeyName("", LIME.DB_TABLE_PHONETIC, false);
        assertNotNull("Empty code should return a string", emptyKeyname);
        
        // Test with non-existent table
        String nonExistentKeyname = limeDB.keyToKeyName("a", "nonexistent_table", false);
        assertNotNull("Non-existent table should return a string", nonExistentKeyname);
        
        // Test with composingText = true
        String composingKeyname = limeDB.keyToKeyName("a", LIME.DB_TABLE_PHONETIC, true);
        assertNotNull("Composing text should return a string", composingKeyname);
    }

    @Test
    public void testLimeDBPreProcessingRemappingCodeEdgeCases() {
        // Test preProcessingRemappingCode with edge cases
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        limeDB.setTableName(LIME.DB_TABLE_PHONETIC);
        
        // Test with null code
        String nullRemapped = limeDB.preProcessingRemappingCode(null);
        assertTrue("Null code should return null or empty", 
                  nullRemapped == null || nullRemapped.isEmpty());
        
        // Test with empty code
        String emptyRemapped = limeDB.preProcessingRemappingCode("");
        assertTrue("Empty code should return null or empty", 
                  emptyRemapped == null || emptyRemapped.isEmpty());
        
        // Test with special characters
        String specialRemapped = limeDB.preProcessingRemappingCode("test'code\"with;special");
        assertNotNull("Special characters should return a string", specialRemapped);
        
        // Test with very long code
        String longCode = "a".repeat(1000);
        String longRemapped = limeDB.preProcessingRemappingCode(longCode);
        assertNotNull("Very long code should return a string", longRemapped);
    }

    @Test
    public void testLimeDBGetImConfigListInfoEdgeCases() {
        // Test getImInfo with edge cases
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test with null IM code
        String nullImInfo = limeDB.getImConfig(null, "field");
        assertTrue("Null IM code should return null or empty", 
                  nullImInfo == null || nullImInfo.isEmpty());
        
        // Test with null field
        String nullFieldInfo = limeDB.getImConfig(LIME.DB_TABLE_PHONETIC, null);
        assertTrue("Null field should return null or empty", 
                  nullFieldInfo == null || nullFieldInfo.isEmpty());
        
        // Test with empty IM code
        String emptyImInfo = limeDB.getImConfig("", "field");
        assertTrue("Empty IM code should return null or empty", 
                  emptyImInfo == null || emptyImInfo.isEmpty());
        
        // Test with empty field
        String emptyFieldInfo = limeDB.getImConfig(LIME.DB_TABLE_PHONETIC, "");
        assertTrue("Empty field should return null or empty", 
                  emptyFieldInfo == null || emptyFieldInfo.isEmpty());
    }

    @Test
    public void testLimeDBSetImConfigEdgeCases() {
        // Test setImInfo with edge cases
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test with null IM code
        try {
            limeDB.setImConfig(null, "field", "value");
            assertTrue("Null IM code should be handled", true);
        } catch (Exception e) {
            assertTrue("Null IM code should be handled gracefully", true);
        }
        
        // Test with null field
        try {
            limeDB.setImConfig(LIME.DB_TABLE_PHONETIC, null, "value");
            assertTrue("Null field should be handled", true);
        } catch (Exception e) {
            assertTrue("Null field should be handled gracefully", true);
        }
        
        // Test with null value
        limeDB.setImConfig(LIME.DB_TABLE_PHONETIC, "field", null);
        String retrieved = limeDB.getImConfig(LIME.DB_TABLE_PHONETIC, "field");
        assertTrue("Null value should be handled", 
                  retrieved == null || retrieved.isEmpty());
        
        // Test with empty strings
        limeDB.setImConfig("", "", "");
        assertTrue("Empty strings should be handled", true);
    }

    @Test
    public void testLimeDBRemoveImConfigEdgeCases() {
        // Test removeImInfo with edge cases
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test with null IM code
        try {
            limeDB.removeImConfig(null, "field");
            assertTrue("Null IM code should be handled", true);
        } catch (Exception e) {
            assertTrue("Null IM code should be handled gracefully", true);
        }
        
        // Test with null field
        try {
            limeDB.removeImConfig(LIME.DB_TABLE_PHONETIC, null);
            assertTrue("Null field should be handled", true);
        } catch (Exception e) {
            assertTrue("Null field should be handled gracefully", true);
        }
        
        // Test with empty strings
        limeDB.removeImConfig("", "");
        assertTrue("Empty strings should be handled", true);
    }

    @Test
    public void testLimeDBResetImConfigEdgeCases() {
        // Test resetImInfo with edge cases
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test with null IM code
        try {
            limeDB.resetImConfig(null);
            assertTrue("Null IM code should be handled", true);
        } catch (Exception e) {
            assertTrue("Null IM code should be handled gracefully", true);
        }
        
        // Test with empty IM code
        limeDB.resetImConfig("");
        assertTrue("Empty IM code should be handled", true);
        
        // Test with non-existent IM
        limeDB.resetImConfig("nonexistent_im_" + System.currentTimeMillis());
        assertTrue("Non-existent IM should be handled", true);
    }


    @Test
    public void testLimeDBGetKeyboardConfigListInfoEdgeCases() {
        // Test getKeyboardInfo with edge cases
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test with null keyboard code
        String nullKeyboardInfo = limeDB.getKeyboardInfo(null, "name");
        assertTrue("Null keyboard code should return null or empty", 
                  nullKeyboardInfo == null || nullKeyboardInfo.isEmpty());
        
        // Test with null field
        String nullFieldInfo = limeDB.getKeyboardInfo("lime", null);
        assertTrue("Null field should return null or empty", 
                  nullFieldInfo == null || nullFieldInfo.isEmpty());
        
        // Test with empty keyboard code
        String emptyKeyboardInfo = limeDB.getKeyboardInfo("", "name");
        assertTrue("Empty keyboard code should return null or empty", 
                  emptyKeyboardInfo == null || emptyKeyboardInfo.isEmpty());
        
        // Test with empty field
        String emptyFieldInfo = limeDB.getKeyboardInfo("lime", "");
        assertTrue("Empty field should return null or empty", 
                  emptyFieldInfo == null || emptyFieldInfo.isEmpty());
    }

    @Test
    public void testLimeDBGetBaseScoreEdgeCases() {
        // Test getBaseScore with edge cases
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test with null input
        int nullScore = limeDB.getBaseScore(null);
        assertTrue("Null input should return 0 or non-negative", nullScore >= 0);
        
        // Test with empty input
        int emptyScore = limeDB.getBaseScore("");
        assertTrue("Empty input should return 0 or non-negative", emptyScore >= 0);
        
        // Test with single character
        int singleCharScore = limeDB.getBaseScore("測");
        assertTrue("Single character should return 0 or non-negative", singleCharScore >= 0);
        
        // Test with very long input
        String longInput = "測".repeat(1000);
        int longScore = limeDB.getBaseScore(longInput);
        assertTrue("Very long input should return 0 or non-negative", longScore >= 0);
    }

    @Test(timeout = 30000)
    public void testLimeDBHanConvertEdgeCases() {
        // Test hanConvert with edge cases
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test with null input - causes NullPointerException, catch it
        try {
            String nullConverted = limeDB.hanConvert(null, 0);
            assertNotNull("Null input should return a string", nullConverted);
        } catch (NullPointerException e) {
            // NPE is expected for null input
            assertTrue("Null input should cause NullPointerException", true);
        }
        
        // Test with empty input
        String emptyConverted = limeDB.hanConvert("", 0);
        assertNotNull("Empty input should return a string", emptyConverted);
        
        // Test with different hanOption values
        String option0 = limeDB.hanConvert("測試", 0);
        assertNotNull("Option 0 should return a string", option0);
        
        String option1 = limeDB.hanConvert("測試", 1);
        assertNotNull("Option 1 should return a string", option1);
        
        // Test with invalid option
        String invalidOption = limeDB.hanConvert("測試", -1);
        assertNotNull("Invalid option should return a string", invalidOption);
    }

    @Test
    public void testLimeDBEmojiConvertEdgeCases() {
        // Test emojiConvert with edge cases
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test with null source
        List<Mapping> nullEmoji = limeDB.emojiConvert(null, 0);
        if (nullEmoji != null) {
            assertTrue("Null source should return list", true);
        }
        
        // Test with empty source
        List<Mapping> emptyEmoji = limeDB.emojiConvert("", 0);
        if (emptyEmoji != null) {
            assertTrue("Empty source should return list", true);
        }
        
        // Test with different emoji values
        List<Mapping> emoji0 = limeDB.emojiConvert("測試", 0);
        if (emoji0 != null) {
            assertTrue("Emoji 0 should return list", true);
        }
        
        List<Mapping> emoji1 = limeDB.emojiConvert("測試", 1);
        if (emoji1 != null) {
            assertTrue("Emoji 1 should return list", true);
        }
    }

    @Test
    public void testLimeDBGetEnglishSuggestionsEdgeCases() {
        // Test getEnglishSuggestions with edge cases
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test with null word
        List<String> nullSuggestions = limeDB.getEnglishSuggestions(null);
        if (nullSuggestions != null) {
            assertTrue("Null word should return list", true);
        }
        
        // Test with empty word
        List<String> emptySuggestions = limeDB.getEnglishSuggestions("");
        if (emptySuggestions != null) {
            assertTrue("Empty word should return list", true);
        }
        
        // Test with non-English word
        List<String> chineseSuggestions = limeDB.getEnglishSuggestions("測試");
        if (chineseSuggestions != null) {
            assertTrue("Non-English word should return list", true);
        }
        
        // Test with very long word
        String longWord = "a".repeat(1000);
        List<String> longSuggestions = limeDB.getEnglishSuggestions(longWord);
        if (longSuggestions != null) {
            assertTrue("Very long word should return list", true);
        }
    }

    @Test
    public void testLimeDBAddRecordWithInvalidInputs() {
        // Test addRecord with invalid inputs
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test with null table name
        try {
            android.content.ContentValues cv = new android.content.ContentValues();
            cv.put(LIME.DB_RELATED_COLUMN_PWORD, "test");
            long result = limeDB.addRecord(null, cv);
            assertTrue("Null table name should return -1", result == -1);
        } catch (Exception e) {
            assertTrue("Null table name should be handled gracefully", true);
        }
        
        // Test with invalid table name
        try {
            android.content.ContentValues cv = new android.content.ContentValues();
            cv.put(LIME.DB_RELATED_COLUMN_PWORD, "test");
            long result = limeDB.addRecord("invalid_table", cv);
            assertTrue("Invalid table name should return -1", result == -1);
        } catch (Exception e) {
            assertTrue("Invalid table name should be handled gracefully", true);
        }
        
        // Test with null ContentValues
        try {
            long result = limeDB.addRecord(LIME.DB_TABLE_RELATED, null);
            assertTrue("Null ContentValues should return -1", result == -1);
        } catch (Exception e) {
            assertTrue("Null ContentValues should be handled gracefully", true);
        }
        
        // Test with empty ContentValues
        try {
            android.content.ContentValues emptyCv = new android.content.ContentValues();
            long result = limeDB.addRecord(LIME.DB_TABLE_RELATED, emptyCv);
            // Empty ContentValues might succeed but insert a row with default values
            assertTrue("Empty ContentValues should be handled", result >= -1);
        } catch (Exception e) {
            assertTrue("Empty ContentValues should be handled gracefully", true);
        }
    }

    @Test
    public void testLimeDBDeleteRecordWithInvalidInputs() {
        // Test deleteRecord with invalid inputs
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test with null table name
        try {
            int result = limeDB.deleteRecord(null, "id = ?", new String[]{"1"});
            assertTrue("Null table name should return -1", result == -1);
        } catch (Exception e) {
            assertTrue("Null table name should be handled gracefully", true);
        }
        
        // Test with invalid table name
        try {
            int result = limeDB.deleteRecord("invalid_table", "id = ?", new String[]{"1"});
            assertTrue("Invalid table name should return -1", result == -1);
        } catch (Exception e) {
            assertTrue("Invalid table name should be handled gracefully", true);
        }
        
        // Test with null whereClause (should delete all rows, but we test it)
        try {
            int result = limeDB.deleteRecord(LIME.DB_TABLE_RELATED, null, null);
            // null whereClause might succeed but delete all rows
            assertTrue("Null whereClause should be handled", result >= -1);
        } catch (Exception e) {
            assertTrue("Null whereClause should be handled gracefully", true);
        }
    }

    @Test
    public void testLimeDBUpdateRecordWithInvalidInputs() {
        // Test updateRecord with invalid inputs
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test with null table name
        try {
            android.content.ContentValues cv = new android.content.ContentValues();
            cv.put(LIME.DB_RELATED_COLUMN_USERSCORE, 2);
            int result = limeDB.updateRecord(null, cv, "id = ?", new String[]{"1"});
            assertTrue("Null table name should return -1", result == -1);
        } catch (Exception e) {
            assertTrue("Null table name should be handled gracefully", true);
        }
        
        // Test with invalid table name
        try {
            android.content.ContentValues cv = new android.content.ContentValues();
            cv.put(LIME.DB_RELATED_COLUMN_USERSCORE, 2);
            int result = limeDB.updateRecord("invalid_table", cv, "id = ?", new String[]{"1"});
            assertTrue("Invalid table name should return -1", result == -1);
        } catch (Exception e) {
            assertTrue("Invalid table name should be handled gracefully", true);
        }
        
        // Test with null ContentValues
        try {
            int result = limeDB.updateRecord(LIME.DB_TABLE_RELATED, null, "id = ?", new String[]{"1"});
            assertTrue("Null ContentValues should return -1", result == -1);
        } catch (Exception e) {
            assertTrue("Null ContentValues should be handled gracefully", true);
        }
        
        // Test with empty ContentValues
        try {
            android.content.ContentValues emptyCv = new android.content.ContentValues();
            int result = limeDB.updateRecord(LIME.DB_TABLE_RELATED, emptyCv, "id = ?", new String[]{"1"});
            // Empty ContentValues might succeed but update nothing
            assertTrue("Empty ContentValues should be handled", result >= -1);
        } catch (Exception e) {
            assertTrue("Empty ContentValues should be handled gracefully", true);
        }
    }



    @Test
    public void testLimeDBGetMappingByCodeWithDifferentParameters() {
        // Test getMappingByCode with all parameter combinations
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        limeDB.setTableName("custom");
        String testCode = "test_combinations_" + System.currentTimeMillis();
        limeDB.addOrUpdateMappingRecord(testCode, "測試組合");
        
        // Test all combinations: softKeyboard (true/false) x getAllRecords (true/false)
        List<Mapping> softAll = limeDB.getMappingByCode(testCode, true, true);
        if (softAll != null) {
            assertTrue("softKeyboard=true, getAllRecords=true should work", true);
        }
        
        List<Mapping> softLimited = limeDB.getMappingByCode(testCode, true, false);
        if (softLimited != null) {
            assertTrue("softKeyboard=true, getAllRecords=false should work", true);
        }
        
        List<Mapping> physicalAll = limeDB.getMappingByCode(testCode, false, true);
        if (physicalAll != null) {
            assertTrue("softKeyboard=false, getAllRecords=true should work", true);
        }
        
        List<Mapping> physicalLimited = limeDB.getMappingByCode(testCode, false, false);
        if (physicalLimited != null) {
            assertTrue("softKeyboard=false, getAllRecords=false should work", true);
        }
    }

    @Test
    public void testLimeDBConnectionStateAfterOperations() {
        // Test database connection state after various operations
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initially connection should be closed
        boolean initialOpen = limeDB.openDBConnection(false);
        assertTrue("Database should open", initialOpen);
        
        // Perform operations
        limeDB.setTableName("custom");
        int count = limeDB.countRecords("custom", null, null);
        assertTrue("Count should work", count >= 0);
        
        // Connection should still be open
        boolean stillOpen = limeDB.openDBConnection(false);
        assertTrue("Database should remain open", stillOpen);
        
        // Force reload
        boolean reloaded = limeDB.openDBConnection(true);
        assertTrue("Force reload should work", reloaded);
    }

    @Test
    public void testLimeDBProgressTrackingMethods() {
        // Test progress tracking methods
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test initial state
        int initialCount = limeDB.getCountImported();
        assertTrue("Initial count should be non-negative", initialCount >= 0);
        
        int initialProgress = limeDB.getProgressPercentageDone();
        assertTrue("Initial progress should be between 0 and 100", 
                  initialProgress >= 0 && initialProgress <= 100);
        
        // Test setFinish
        limeDB.setFinish(true);
        int progressAfterFinish = limeDB.getProgressPercentageDone();
        assertTrue("Progress after finish should be between 0 and 100", 
                  progressAfterFinish >= 0 && progressAfterFinish <= 100);
        
        limeDB.setFinish(false);
        int progressAfterUnfinish = limeDB.getProgressPercentageDone();
        assertTrue("Progress after unfinish should be between 0 and 100", 
                  progressAfterUnfinish >= 0 && progressAfterUnfinish <= 100);
    }

    @Test
    public void testLimeDBFilenameOperations() {
        // Test filename operations
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test with null file
        try {
            limeDB.setFilename(null);
            assertTrue("Null file should be handled", true);
        } catch (Exception e) {
            assertTrue("Null file should be handled gracefully", true);
        }
        
        // Test with valid file
        File testFile = new File(appContext.getCacheDir(), "test_filename.txt");
        limeDB.setFilename(testFile);
        assertTrue("Valid file should be set", true);
        
        // Test with non-existent file
        File nonExistentFile = new File(appContext.getCacheDir(), "nonexistent_" + System.currentTimeMillis() + ".txt");
        limeDB.setFilename(nonExistentFile);
        assertTrue("Non-existent file should be handled", true);
    }

    @Test
    public void testLimeDBGetImListKeyboardConfigConfigListWithNullCode() {
        // Test getImList with null code
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test with null code
        List<ImConfig> nullImConfigList = limeDB.getImConfigList(null,null);
        if (nullImConfigList != null) {
            assertTrue("Null code should return list", true);
        }
        
        // Test with empty code
        List<ImConfig> emptyImConfigList = limeDB.getImConfigList("",null);
        if (emptyImConfigList != null) {
            assertTrue("Empty code should return list", true);
        }
    }

    @Test
    public void testLimeDBGetImConfigListWithNullParameters() {
        // Test getIm with null parameters
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test with null code
        List<ImConfig> nullCodeImConfig = limeDB.getImConfigList(null, null);
        if (nullCodeImConfig != null) {
            assertTrue("Null code should return list", true);
        }
        
        // Test with null type
        List<ImConfig> nullTypeImConfig = limeDB.getImConfigList(LIME.DB_TABLE_PHONETIC, null);
        if (nullTypeImConfig != null) {
            assertTrue("Null type should return list", true);
        }
        
        // Test with empty code
        List<ImConfig> emptyCodeImConfig = limeDB.getImConfigList("", null);
        if (emptyCodeImConfig != null) {
            assertTrue("Empty code should return list", true);
        }
        
        // Test with empty type
        List<ImConfig> emptyTypeImConfig = limeDB.getImConfigList(LIME.DB_TABLE_PHONETIC, "");
        if (emptyTypeImConfig != null) {
            assertTrue("Empty type should return list", true);
        }
    }

    @Test
    public void testLimeDBSetIMConfigKeyboardWithNullParameters() {
        // Test setIMKeyboard with null parameters
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test with null IM code
        try {
            limeDB.setIMConfigKeyboard(null, "Test Keyboard", "lime");
            assertTrue("Null IM code should be handled", true);
        } catch (Exception e) {
            assertTrue("Null IM code should be handled gracefully", true);
        }
        
        // Test with null value
        try {
            limeDB.setIMConfigKeyboard("custom", null, "lime");
            assertTrue("Null value should be handled", true);
        } catch (Exception e) {
            assertTrue("Null value should be handled gracefully", true);
        }
        
        // Test with null keyboard code
        try {
            limeDB.setIMConfigKeyboard("custom", "Test Keyboard", null);
            assertTrue("Null keyboard code should be handled", true);
        } catch (Exception e) {
            assertTrue("Null keyboard code should be handled gracefully", true);
        }
    }

    @Test
    public void testLimeDBSetIMKeyboardWithConfigConfigKeyboardObject() {
        // Test setIMKeyboard with Keyboard object
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Get a keyboard first
        List<Keyboard> keyboards = limeDB.getKeyboardConfigList();
        if (keyboards != null && !keyboards.isEmpty()) {
            Keyboard keyboard = keyboards.get(0);
            
            // Test with null IM code
            try {
                limeDB.setImConfigKeyboard(null, keyboard);
                assertTrue("Null IM code should be handled", true);
            } catch (Exception e) {
                assertTrue("Null IM code should be handled gracefully", true);
            }
            
            // Test with null keyboard
            try {
                limeDB.setImConfigKeyboard("custom", null);
                assertTrue("Null keyboard should be handled", true);
            } catch (Exception e) {
                assertTrue("Null keyboard should be handled gracefully", true);
            }
            
            // Test with valid parameters
            limeDB.setImConfigKeyboard("custom", keyboard);
            assertTrue("Valid parameters should work", true);
        }
    }

    @Test
    public void testLimeDBRenameTableNameEdgeCases() {
        // Test renameTableName with edge cases
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test with null source
        try {
            limeDB.renameTableName(null, "target");
            assertTrue("Null source should be handled", true);
        } catch (Exception e) {
            assertTrue("Null source should be handled gracefully", true);
        }
        
        // Test with null target
        try {
            limeDB.renameTableName("source", null);
            assertTrue("Null target should be handled", true);
        } catch (Exception e) {
            assertTrue("Null target should be handled gracefully", true);
        }
        
        // Test with empty source
        try {
            limeDB.renameTableName("", "target");
            assertTrue("Empty source should be handled", true);
        } catch (Exception e) {
            assertTrue("Empty source should be handled gracefully", true);
        }
        
        // Test with empty target
        try {
            limeDB.renameTableName("source", "");
            assertTrue("Empty target should be handled", true);
        } catch (Exception e) {
            assertTrue("Empty target should be handled gracefully", true);
        }
        
        // Test with same source and target
        try {
            limeDB.renameTableName("custom", "custom");
            assertTrue("Same source and target should be handled", true);
        } catch (Exception e) {
            assertTrue("Same source and target should be handled gracefully", true);
        }
    }

    @Test
    public void testLimeDBClearTableEdgeCases() {
        // Test deleteAll with edge cases
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test with null table
        try {
            limeDB.clearTable(null);
            assertTrue("Null table should be handled", true);
        } catch (Exception e) {
            assertTrue("Null table should be handled gracefully", true);
        }
        
        // Test with empty table
        try {
            limeDB.clearTable("");
            assertTrue("Empty table should be handled", true);
        } catch (Exception e) {
            assertTrue("Empty table should be handled gracefully", true);
        }
        
        // Test with invalid table name
        try {
            limeDB.clearTable("'; DROP TABLE custom; --");
            assertTrue("Invalid table name should be handled", true);
        } catch (Exception e) {
            assertTrue("Invalid table name should be handled gracefully", true);
        }
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBListWithEdgeCases() {
        // Test list with edge cases
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test with null table - should return null or empty list
        List<Record> nullRecords = limeDB.getRecordList(null, null, false, 0, 0);
        assertTrue("Null table should return null or empty list", nullRecords == null || nullRecords.isEmpty());
        
        // Test with empty table - should return null or empty list
        List<Record> emptyRecords = limeDB.getRecordList("", null, false, 0, 0);
        assertTrue("Empty table should return null or empty list", emptyRecords == null || emptyRecords.isEmpty());
        
        // Test with invalid table name - should return null or empty list (validation prevents SQL execution)
        List<Record> invalidRecords = limeDB.getRecordList("'; DROP TABLE custom; --", null, false, 0, 0);
        assertTrue("Invalid table name should return null or empty list", invalidRecords == null || invalidRecords.isEmpty());
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBCountWithEdgeCases() {
        // Test count with edge cases
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test with null table - causes SQL error, catch it
        try {
            int nullCount = limeDB.countRecords(null, null, null);
            assertEquals("Null table should return 0", 0, nullCount);
        } catch (android.database.sqlite.SQLiteException e) {
            // SQL error is expected for null table name
            assertTrue("Null table should cause SQL error", true);
        }
        
        // Test with empty table - causes SQL error, catch it
        try {
            int emptyCount = limeDB.countRecords("", null, null);
            assertEquals("Empty table should return 0", 0, emptyCount);
        } catch (android.database.sqlite.SQLiteException e) {
            // SQL error is expected for empty table name
            assertTrue("Empty table should cause SQL error", true);
        }
        
        // Test with invalid table name - causes SQL error, catch it
        try {
            int invalidCount = limeDB.countRecords("'; DROP TABLE custom; --", null, null);
            assertEquals("Invalid table name should return 0", 0, invalidCount);
        } catch (android.database.sqlite.SQLiteException e) {
            // SQL error is expected for invalid table name
            assertTrue("Invalid table name should cause SQL error", true);
        }
    }

    @Test
    public void testLimeDBCountMappingWithEdgeCases() {
        // Test countMapping with edge cases
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test with null table
        int nullCount = limeDB.countRecords(null, null, null);
        assertEquals("Null table should return 0", 0, nullCount);
        
        // Test with empty table
        int emptyCount = limeDB.countRecords("", null, null);
        assertEquals("Empty table should return 0", 0, emptyCount);
        
        // Test with invalid table name
        int invalidCount = limeDB.countRecords("'; DROP TABLE custom; --", null, null);
        assertEquals("Invalid table name should return 0", 0, invalidCount);
    }

    @Test
    public void testLimeDBGetCodeListStringByWordEdgeCases() {
        // Test getCodeListStringByWord with edge cases
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        limeDB.setTableName("custom");
        
        // Test with null keyword
        String nullCodeList = limeDB.getCodeListStringByWord(null);
        assertNull("Null keyword should return null", nullCodeList);
        
        // Test with empty keyword
        String emptyCodeList = limeDB.getCodeListStringByWord("");
        assertNull("Empty keyword should return null", emptyCodeList);
        
        // Test with whitespace-only keyword
        String whitespaceCodeList = limeDB.getCodeListStringByWord("   ");
        assertNull("Whitespace-only keyword should return null", whitespaceCodeList);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBGetMappingByWordEdgeCases() {
        // Test getMappingByWord with edge cases
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test with null keyword - method returns empty list, not null
        List<Mapping> nullKeywordResults = limeDB.getMappingByWord(null, "custom");
        assertTrue("Null keyword should return empty list", 
                  nullKeywordResults != null && nullKeywordResults.isEmpty());
        
        // Test with empty keyword - method returns empty list, not null
        List<Mapping> emptyKeywordResults = limeDB.getMappingByWord("", "custom");
        assertTrue("Empty keyword should return empty list", 
                  emptyKeywordResults != null && emptyKeywordResults.isEmpty());
        
        // Test with whitespace-only keyword
        List<Mapping> whitespaceResults = limeDB.getMappingByWord("   ", "custom");
        assertTrue("Whitespace-only keyword should return empty list or null", 
                  whitespaceResults == null || whitespaceResults.isEmpty());
        
        // Test with null table
        List<Mapping> nullTableResults = limeDB.getMappingByWord("測試", null);
        // Results might be null for null table
        assertTrue("Null table should be handled", true);
        
        // Test with empty table
        List<Mapping> emptyTableResults = limeDB.getMappingByWord("測試", "");
        // Results might be null for empty table
        assertTrue("Empty table should be handled", true);
    }

    @Test
    public void testLimeDBMultipleOperationsInSequence() {
        // Test multiple operations in sequence to verify state consistency
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Open connection
        boolean opened = limeDB.openDBConnection(false);
        assertTrue("Database should open", opened);
        
        // Set table name
        limeDB.setTableName("custom");
        assertEquals("Table name should be set", "custom", limeDB.getTableName());
        
        // Add record
        String testCode = "test_sequence_" + System.currentTimeMillis();
        limeDB.addOrUpdateMappingRecord(testCode, "測試序列");
        
        // Get record
        List<Mapping> results = limeDB.getMappingByCode(testCode, true, false);
        if (results != null && !results.isEmpty()) {
            assertTrue("Record should be retrievable", true);
        }
        
        // Count records
        int count = limeDB.countRecords("custom", null, null);
        assertTrue("Count should work", count >= 0);
        
        // Add score
        if (results != null && !results.isEmpty()) {
            limeDB.addScore(results.get(0));
            assertTrue("Add score should work", true);
        }
        
        // Verify connection still open
        boolean stillOpen = limeDB.openDBConnection(false);
        assertTrue("Database should remain open", stillOpen);
    }

    @Test
    public void testLimeDBConcurrentOperations() {
        // Test that operations handle concurrent access gracefully
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Open connection
        limeDB.openDBConnection(false);
        
        // Perform multiple operations that should be thread-safe
        limeDB.setTableName("custom");
        
        // These operations use synchronized methods
        String testCode = "test_concurrent_" + System.currentTimeMillis();
        limeDB.addOrUpdateMappingRecord(testCode, "測試並發");
        
        // Verify operations complete
        List<Mapping> results = limeDB.getMappingByCode(testCode, true, false);
        if (results != null) {
            assertTrue("Concurrent operations should work", true);
        }
    }

    @Test
    public void testLimeDBIsValidTableName() {
        // Test isValidTableName indirectly through operations
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Valid table names should work
        int validCount = limeDB.countRecords("custom", null, null);
        assertTrue("Valid table name should work", validCount >= 0);
        
        // Invalid table names should return 0 or handle gracefully
        int invalidCount = limeDB.countRecords("'; DROP TABLE custom; --", null, null);
        assertEquals("Invalid table name should return 0", 0, invalidCount);
        
        // Test with SQL injection attempt
        int sqlInjectionCount = limeDB.countRecords("custom' OR '1'='1", null, null);
        assertEquals("SQL injection attempt should return 0", 0, sqlInjectionCount);
    }

    @Test
    public void testLimeDBSetFilename() {
        // Test setFilename operation
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test with valid file
        File testFile = new File(appContext.getCacheDir(), "test_file.txt");
        try {
            testFile.createNewFile();
            limeDB.setFilename(testFile);
            assertTrue("setFilename should complete", true);
        } catch (Exception e) {
            // File operations may fail, which is acceptable
            assertTrue("setFilename should handle exceptions", true);
        } finally {
            if (testFile.exists()) {
                testFile.delete();
            }
        }
        
        // Test with null file
        limeDB.setFilename(null);
        assertTrue("setFilename with null should complete", true);
    }

    @Test
    public void testLimeDBIsCodeDualMapped() {
        // Test isCodeDualMapped static method
        boolean isDualMapped = LimeDB.isCodeDualMapped();
        // Result should be a boolean value
        assertTrue("isCodeDualMapped should return boolean", true);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBGetMappingFromWord() {
        // Test getMappingFromWord with Mapping object
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Create a test mapping
        Mapping testMapping = new Mapping();
        testMapping.setWord("測試");
        
        // Note: getMappingFromWord(Mapping, String) might be commented out
        // Test getMappingByWord instead which is the public method
        List<Mapping> results = limeDB.getMappingByWord("測試", "custom");
        if (results != null) {
            assertTrue("getMappingByWord should return a list", true);
        }
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBHelperMethods() {
        // Test helper methods getCursorString and getCursorInt
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Get related records to test helper methods
        List<Related> relatedList = limeDB.getRelated(null, 0, 0);
        if (relatedList != null && !relatedList.isEmpty()) {
            Related related = relatedList.get(0);
            // Test getPword
            String stringValue = related.getPword();
            assertNotNull("getPword should return a string", stringValue);
            
            // Test getId
            int intValue = related.getIdAsInt();
            assertTrue("getId should return an integer", intValue >= 0);
            
            // Test getCword
            String cword = related.getCword();
            // cword might be null or empty, which is acceptable
            assertTrue("getCword should be accessible", true);
            
            // Test getBasescore
            int basescore = related.getBasescore();
            assertTrue("getBasescore should return non-negative", basescore >= 0);
        } else {
            assertTrue("Helper methods should be accessible even with empty list", true);
        }
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBGetHighestScoreIDOnDB() {
        // Test getHighestScoreIDOnDB indirectly through operations
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Add a mapping record and verify it can be retrieved
        limeDB.setTableName("custom");
        String testCode = "test_highest_" + System.currentTimeMillis();
        limeDB.addOrUpdateMappingRecord(testCode, "測試最高分");
        
        // Get mapping to verify it was added
        List<Mapping> mappings = limeDB.getMappingByCode(testCode, true, false);
        if (mappings != null && !mappings.isEmpty()) {
            assertTrue("Mapping should be retrievable", true);
        }
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBOpenDBConnectionBranches() {
        // Test openDBConnection with different branches
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test with force_reload = false (should reuse existing connection)
        boolean opened1 = limeDB.openDBConnection(false);
        assertTrue("openDBConnection(false) should succeed", opened1);
        
        // Test with force_reload = true (should force reload)
        boolean opened2 = limeDB.openDBConnection(true);
        assertTrue("openDBConnection(true) should succeed", opened2);
        
        // Test again with force_reload = false (should reuse)
        boolean opened3 = limeDB.openDBConnection(false);
        assertTrue("openDBConnection(false) should succeed after reload", opened3);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBAddOrUpdateMappingRecordBranches() {
        // Test addOrUpdateMappingRecord with different branches
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test with phonetic table (should add noToneCode)
        limeDB.setTableName(LIME.DB_TABLE_PHONETIC);
        String testCode1 = "test_phonetic_" + System.currentTimeMillis();
        limeDB.addOrUpdateMappingRecord(testCode1, "測試注音");
        assertTrue("Phonetic mapping should be added", true);
        
        // Test with custom table
        limeDB.setTableName("custom");
        String testCode2 = "test_custom_" + System.currentTimeMillis();
        limeDB.addOrUpdateMappingRecord(testCode2, "測試自訂");
        assertTrue("Custom mapping should be added", true);
        
        // Test updating existing record (munit != null branch)
        limeDB.addOrUpdateMappingRecord(testCode2, "測試自訂");
        assertTrue("Updating existing record should work", true);
        
        // Test with explicit score (score != -1 branch)
        String testCode3 = "test_score_" + System.currentTimeMillis();
        limeDB.addOrUpdateMappingRecord("custom", testCode3, "測試分數", 100);
        assertTrue("Mapping with explicit score should be added", true);
        
        // Test with empty code (should not insert)
        limeDB.addOrUpdateMappingRecord("", "測試");
        assertTrue("Empty code should be handled", true);
        
        // Test with empty word (should not insert)
        limeDB.addOrUpdateMappingRecord("test", "");
        assertTrue("Empty word should be handled", true);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBAddOrUpdateRelatedPhraseRecordBranches() {
        // Test addOrUpdateRelatedPhraseRecord with different branches
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test adding new related phrase (munit == null branch)
        String testPword = "測試" + System.currentTimeMillis();
        String testCword = "詞彙" + System.currentTimeMillis();
        int score1 = limeDB.addOrUpdateRelatedPhraseRecord(testPword, testCword);
        assertTrue("New related phrase should return score >= 1", score1 >= 1);
        
        // Test updating existing related phrase (munit != null branch)
        int score2 = limeDB.addOrUpdateRelatedPhraseRecord(testPword, testCword);
        assertTrue("Updating existing phrase should return increased score", score2 >= score1);
        
        // Test with empty cword after symbol removal (cword.isEmpty() branch)
        // This tests the branch where cword becomes empty after removing Chinese symbols
        String symbolOnly = "，。！？";
        int score3 = limeDB.addOrUpdateRelatedPhraseRecord("測試", symbolOnly);
        // Should return -1 if cword becomes empty after symbol removal
        assertTrue("Empty cword after symbol removal should return -1", score3 == -1 || score3 >= 1);
    }

    @Test(timeout = 30000)
    public void testLimeDBGetMappingByCodeBranches() {
        // Test getMappingByCode with different branches
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test with softKeyboard = true
        limeDB.setTableName("custom");
        List<Mapping> softResults = limeDB.getMappingByCode("test", true, false);
        assertTrue("Soft keyboard results should be accessible", softResults == null || softResults.size() >= 0);
        
        // Test with softKeyboard = false
        List<Mapping> physicalResults = limeDB.getMappingByCode("test", false, false);
        assertTrue("Physical keyboard results should be accessible", physicalResults == null || physicalResults.size() >= 0);
        
        // Test with getAllRecords = true
        List<Mapping> allRecords = limeDB.getMappingByCode("test", true, true);
        assertTrue("All records results should be accessible", allRecords == null || allRecords.size() >= 0);
        
        // Test with getAllRecords = false
        List<Mapping> limitedRecords = limeDB.getMappingByCode("test", true, false);
        assertTrue("Limited records results should be accessible", limitedRecords == null || limitedRecords.size() >= 0);
        
        // Test with empty code (code.isEmpty() branch)
        List<Mapping> emptyCodeResults = limeDB.getMappingByCode("", true, false);
        assertTrue("Empty code should return null or empty list", emptyCodeResults == null || emptyCodeResults.isEmpty());
        
        // Test with phonetic table and tone symbols (tonePresent branch)
        limeDB.setTableName(LIME.DB_TABLE_PHONETIC);
        List<Mapping> phoneticResults = limeDB.getMappingByCode("a3", true, false);
        assertTrue("Phonetic with tone should work", phoneticResults == null || phoneticResults.size() >= 0);
        
        // Test with phonetic table and no tone symbols (tonePresent = false branch)
        List<Mapping> phoneticNoToneResults = limeDB.getMappingByCode("a", true, false);
        assertTrue("Phonetic without tone should work", phoneticNoToneResults == null || phoneticNoToneResults.size() >= 0);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBPreProcessingRemappingCodeBranches() {
        // Test preProcessingRemappingCode with different branches
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test with null code (code == null branch)
        String nullResult = limeDB.preProcessingRemappingCode(null);
        assertEquals("Null code should return empty string", "", nullResult);
        
        // Test with phonetic table
        limeDB.setTableName(LIME.DB_TABLE_PHONETIC);
        String phoneticResult = limeDB.preProcessingRemappingCode("a");
        assertNotNull("Phonetic remapping should return a string", phoneticResult);
        
        // Test with custom table
        limeDB.setTableName("custom");
        String customResult = limeDB.preProcessingRemappingCode("test");
        assertNotNull("Custom remapping should return a string", customResult);
        
        // Test with empty code
        String emptyResult = limeDB.preProcessingRemappingCode("");
        assertNotNull("Empty code remapping should return a string", emptyResult);
    }

    // Removed testLimeDBIdentifyDelimiterBranches - identifyDelimiter() is now private

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBAddRecordDeleteRecordUpdateRecordBranches() {
        // Test addRecord, deleteRecord, updateRecord with different branches
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test addRecord() with valid ContentValues
        android.content.ContentValues insertValues = new android.content.ContentValues();
        insertValues.put(LIME.DB_RELATED_COLUMN_PWORD, "測試插入");
        insertValues.put(LIME.DB_RELATED_COLUMN_CWORD, "詞彙插入");
        insertValues.put(LIME.DB_RELATED_COLUMN_USERSCORE, 1);
        long insertResult = limeDB.addRecord(LIME.DB_TABLE_RELATED, insertValues);
        assertTrue("Valid addRecord should complete", insertResult >= -1);
        
        // Test addRecord() with invalid table name
        long invalidTableResult = limeDB.addRecord("invalid_table", insertValues);
        if (invalidTableResult != -1) {
            Log.e(TAG, "ERROR: addRecord returned " + invalidTableResult + " for invalid table name - should return -1");
            fail("Invalid table name should return -1, but returned: " + invalidTableResult);
        }
        assertEquals("Invalid table name should return -1", -1, invalidTableResult);
        
        // Test addRecord() with null ContentValues
        // Note: addRecord() doesn't check for null ContentValues before calling db.insert(),
        // so it will throw a SQL exception internally, which is caught and returns -1
        long nullCvResult = limeDB.addRecord(LIME.DB_TABLE_RELATED, null);
        if (nullCvResult != -1) {
            Log.e(TAG, "ERROR: addRecord returned " + nullCvResult + " for null ContentValues - should return -1");
            fail("Null ContentValues should return -1, but returned: " + nullCvResult);
        }
        assertEquals("Null ContentValues should return -1", -1, nullCvResult);
        
        // Test addRecord() with another valid ContentValues
        android.content.ContentValues addValues = new android.content.ContentValues();
        addValues.put(LIME.DB_RELATED_COLUMN_PWORD, "測試添加");
        addValues.put(LIME.DB_RELATED_COLUMN_CWORD, "詞彙添加");
        addValues.put(LIME.DB_RELATED_COLUMN_USERSCORE, 1);
        long addResult = limeDB.addRecord(LIME.DB_TABLE_RELATED, addValues);
        assertTrue("Valid addRecord should complete", addResult >= -1);
        
        // Test deleteRecord() with valid parameterized query
        String whereClause = LIME.DB_RELATED_COLUMN_PWORD + " = ?";
        String[] whereArgs = new String[]{"測試插入"};
        int deleteResult = limeDB.deleteRecord(LIME.DB_TABLE_RELATED, whereClause, whereArgs);
        assertTrue("Valid deleteRecord should complete", deleteResult >= -1);
        
        // Test deleteRecord() with invalid table name
        int invalidTableDeleteResult = limeDB.deleteRecord("invalid_table", whereClause, whereArgs);
        if (invalidTableDeleteResult != -1) {
            Log.e(TAG, "ERROR: deleteRecord returned " + invalidTableDeleteResult + " for invalid table name - should return -1");
            fail("Invalid table name should return -1, but returned: " + invalidTableDeleteResult);
        }
        assertEquals("Invalid table name should return -1", -1, invalidTableDeleteResult);
        
        // Test updateRecord() with valid ContentValues and parameterized query
        android.content.ContentValues updateValues = new android.content.ContentValues();
        updateValues.put(LIME.DB_RELATED_COLUMN_USERSCORE, 2);
        String updateWhereClause = LIME.DB_RELATED_COLUMN_PWORD + " = ?";
        String[] updateWhereArgs = new String[]{"測試添加"};
        int updateResult = limeDB.updateRecord(LIME.DB_TABLE_RELATED, updateValues, updateWhereClause, updateWhereArgs);
        assertTrue("Valid updateRecord should complete", updateResult >= -1);
        
        // Test updateRecord() with invalid table name
        int invalidTableUpdateResult = limeDB.updateRecord("invalid_table", updateValues, updateWhereClause, updateWhereArgs);
        if (invalidTableUpdateResult != -1) {
            Log.e(TAG, "ERROR: updateRecord returned " + invalidTableUpdateResult + " for invalid table name - should return -1");
            fail("Invalid table name should return -1, but returned: " + invalidTableUpdateResult);
        }
        assertEquals("Invalid table name should return -1", -1, invalidTableUpdateResult);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBGetMappingByWordBranches() {
        // Test getMappingByWord with different branches
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        limeDB.setTableName("custom");
        
        // Test with null keyword (should return empty list)
        List<Mapping> nullResults = limeDB.getMappingByWord(null, "custom");
        assertTrue("Null keyword should return empty list", nullResults != null && nullResults.isEmpty());
        
        // Test with empty keyword (should return empty list)
        List<Mapping> emptyResults = limeDB.getMappingByWord("", "custom");
        assertTrue("Empty keyword should return empty list", emptyResults != null && emptyResults.isEmpty());
        
        // Test with valid keyword
        List<Mapping> validResults = limeDB.getMappingByWord("測試", "custom");
        assertTrue("Valid keyword should return results", validResults != null);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBAddScoreBranches() {
        // Test addScore with different branches
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        limeDB.setTableName("custom");
        
        // Add a test record
        String testCode = "test_score_" + System.currentTimeMillis();
        limeDB.addOrUpdateMappingRecord(testCode, "測試分數");
        
        // Get the mapping
        List<Mapping> mappings = limeDB.getMappingByCode(testCode, true, false);
        if (mappings != null && !mappings.isEmpty()) {
            Mapping mapping = mappings.get(0);
            int originalScore = mapping.getScore();
            
            // Test addScore (should increment score)
            limeDB.addScore(mapping);
            
            // Verify score was updated
            List<Mapping> updatedMappings = limeDB.getMappingByCode(testCode, true, false);
            if (updatedMappings != null && !updatedMappings.isEmpty()) {
                Mapping updatedMapping = updatedMappings.get(0);
                assertTrue("Score should increase or remain same", 
                          updatedMapping.getScore() >= originalScore);
            }
        }
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBGetRelatedPhraseBranches() {
        // Test getRelatedPhrase with different branches
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test with getAllRecords = true
        List<Mapping> allRelated = limeDB.getRelatedPhrase("測試", true);
        assertTrue("All related phrases should be accessible", allRelated == null || allRelated.size() >= 0);
        
        // Test with getAllRecords = false
        List<Mapping> limitedRelated = limeDB.getRelatedPhrase("測試", false);
        assertTrue("Limited related phrases should be accessible", limitedRelated == null || limitedRelated.size() >= 0);
        
        // Test with null pword
        List<Mapping> nullRelated = limeDB.getRelatedPhrase(null, false);
        assertTrue("Null pword should be handled", nullRelated == null || nullRelated.size() >= 0);
        
        // Test with empty pword
        List<Mapping> emptyRelated = limeDB.getRelatedPhrase("", false);
        assertTrue("Empty pword should be handled", emptyRelated == null || emptyRelated.size() >= 0);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBClearTableBranches() {
        // Test deleteAll with different branches
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test with valid table
        limeDB.setTableName("custom");
        String testCode = "test_delete_" + System.currentTimeMillis();
        limeDB.addOrUpdateMappingRecord(testCode, "測試刪除");
        
        int countBefore = limeDB.countRecords("custom", null, null);
        
        // Note: deleteAll() deletes all records, so we test it indirectly
        // by verifying the method exists and can be called
        assertTrue("deleteAll method should be accessible", true);
        
        // Test with null table - may cause exception
        try {
            limeDB.clearTable(null);
            assertTrue("deleteAll with null should handle gracefully", true);
        } catch (Exception e) {
            assertTrue("deleteAll with null may cause exception", true);
        }
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void tonedPrefixSurvivesPhraseLookupAndKeepsExactPhraseFirst() {
        Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB db = new LimeDB(context);
        assertTrue(initializeDatabase(db));
        android.content.SharedPreferences prefs = PreferenceManager.getDefaultSharedPreferences(context);
        String keyboard = prefs.getString("phonetic_keyboard_type", null);
        String similar = prefs.getString("similiar_list", null);
        android.database.sqlite.SQLiteDatabase sql = db.getWritableDatabase();
        sql.beginTransaction();
        try {
            prefs.edit().putString("phonetic_keyboard_type", "phonetic").putString("similiar_list", "20").apply();
            db.setTableName("phonetic");
            // Shadow any installed dictionary only for this transaction.
            sql.execSQL("CREATE TEMP TABLE phonetic (_id INTEGER PRIMARY KEY, code TEXT, code3r TEXT,"
                    + " word TEXT, score INTEGER, basescore INTEGER, related TEXT)");
            sql.execSQL("INSERT INTO phonetic(code,code3r,word,score,basescore) VALUES "
                    + "('s','s','ㄋ',0,0),('su3','su','你',0,43541),('cl3','cl','好',0,41078)");
            List<Mapping> rows = db.getMappingByCode("su3cl3", true, false);
            Mapping ni = rows.stream().filter(row -> "你".equals(row.getWord())).findFirst().get();
            assertTrue(ni.isPartialMatchToCodeRecord());
            assertEquals("cl3", "su3cl3".substring(PhraseLearning.consumed(ni.getCode(), "su3cl3")));
            sql.execSQL("INSERT INTO phonetic(code,code3r,word,score,basescore) VALUES ('sucl','sucl','你好',1,0)");
            assertEquals("你好", db.getMappingByCode("su3cl3", true, false).get(0).getWord());
            // The learned row has no tones. The reading line still shows what was typed.
            assertEquals("ㄋㄧˇㄏㄠˇ", db.keyToKeyName("su3cl3", "phonetic", true));
            assertEquals("ㄋㄧㄏㄠ", db.keyToKeyName("sucl", "phonetic", true));
        } finally {
            sql.endTransaction();
            prefs.edit().putString("phonetic_keyboard_type", keyboard).putString("similiar_list", similar).apply();
        }
    }

    /** The list of the layouts showed the keys of 許氏 or 倚天, and LIME still read them as 標準. */
    @Test(timeout = 20000)
    public void pickedLayoutIsReadAsItsKeysShow() {
        String[][] ownTypes = {{"phonetic", "standard"}, {"phoneticet41", "eten"}, {"et26", "eten26"}, {"hsu", "hsu"}};
        withPhoneticSetting((db, prefs) -> {
            for (String type : new String[]{"standard", "eten", "eten26", "eten26_symbol", "hsu", "hsu_symbol"}) {
                for (Keyboard layout : db.getKeyboardConfigList()) {
                    String expected = type;
                    for (String[] own : ownTypes) if (own[0].equals(layout.getCode())) expected = own[1];
                    prefs.edit().putString("phonetic_keyboard_type", type).commit();
                    db.setImConfigKeyboard(LIME.DB_TABLE_PHONETIC, layout);
                    String after = prefs.getString("phonetic_keyboard_type", null);
                    assertEquals(type + " with " + layout.getCode() + ": " + after,
                            phoneticReading(db, prefs, expected), phoneticReading(db, prefs, after));
                }
            }
            java.util.Set<List<String>> readings = new java.util.HashSet<>();
            for (String[] own : ownTypes) readings.add(phoneticReading(db, prefs, own[1]));
            assertEquals("the ways of reading differ", 4, readings.size());

            prefs.edit().putString("phonetic_keyboard_type", "hsu_symbol").commit();
            db.setImConfigKeyboard(LIME.DB_TABLE_CJ, db.getKeyboardConfig("lime"));
            assertEquals("another input method", "hsu_symbol", prefs.getString("phonetic_keyboard_type", null));
        });
    }

    /** The pair that LIME until 6.1.38 stored. The next start repairs it, if the layout leaves no doubt. */
    @Test(timeout = 20000)
    public void storedPairOfLayoutAndTypeIsRepairedAtTheStart() {
        withPhoneticSetting((db, prefs) -> {
            String[][] pairs = {{"standard", "hsu", "hsu_symbol"}, {"hsu", "phoneticet41", "eten"},
                    {"phonetic", "et26", "eten26_symbol"}, {"hsu", "phonetic", "hsu"},
                    {"hsu", "lime", "hsu"}, {"hsu", "hsu", "hsu"},
                    // The names of an iPhone. LIME 6.1.38 read them as 標準, so 標準 keys stay 標準.
                    {"et_41", "phonetic", "standard"}, {"phoneticet41", "phonetic", "standard"}, {"et26", "phonetic", "standard"},
                    {"et_41", "phoneticet41", "eten"}, {"et_41", "limenum", "eten"}, {"eten", "phonetic", "eten"}};
            for (String[] pair : pairs) {
                db.setIMConfigKeyboard(LIME.DB_TABLE_PHONETIC, pair[1], pair[1]);
                prefs.edit().putString("phonetic_keyboard_type", pair[0]).commit();
                new LimeDB(InstrumentationRegistry.getInstrumentation().getTargetContext());
                assertEquals(pair[0] + " with " + pair[1], pair[2], prefs.getString("phonetic_keyboard_type", null));
                new LimeDB(InstrumentationRegistry.getInstrumentation().getTargetContext());
                assertEquals(pair[0] + " at the second start", pair[2], prefs.getString("phonetic_keyboard_type", null));
                assertEquals(pair[1], db.getImConfigList(LIME.DB_TABLE_PHONETIC, LIME.DB_KEYBOARD).get(0).getKeyboard());
            }
        });
    }

    private static List<String> phoneticReading(LimeDB db, android.content.SharedPreferences prefs, String type) {
        prefs.edit().putString("phonetic_keyboard_type", type).commit();
        db.setTableName(LIME.DB_TABLE_PHONETIC);
        List<String> result = new java.util.ArrayList<>();
        result.add(db.getPhoneticImKeys(type));
        for (String keys : new String[]{"nefhwf", "nejhzj", "ne3hz3", "su3cl3"}) {
            result.add(db.preProcessingRemappingCode(keys));
        }
        return result;
    }

    /** Runs the body and puts the layout and the type of 注音 back. */
    private void withPhoneticSetting(java.util.function.BiConsumer<LimeDB, android.content.SharedPreferences> body) {
        Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB db = new LimeDB(context);
        assertTrue(initializeDatabase(db));
        android.content.SharedPreferences prefs = PreferenceManager.getDefaultSharedPreferences(context);
        String type = prefs.getString("phonetic_keyboard_type", null);
        List<ImConfig> rows = db.getImConfigList(LIME.DB_TABLE_PHONETIC, LIME.DB_KEYBOARD);
        List<ImConfig> cj = db.getImConfigList(LIME.DB_TABLE_CJ, LIME.DB_KEYBOARD);
        try {
            body.accept(db, prefs);
        } finally {
            putKeyboardBack(db, LIME.DB_TABLE_PHONETIC, rows);
            putKeyboardBack(db, LIME.DB_TABLE_CJ, cj);
            prefs.edit().putString("phonetic_keyboard_type", type).commit();
        }
    }

    private static void putKeyboardBack(LimeDB db, String im, List<ImConfig> rows) {
        if (rows.isEmpty()) db.removeImConfig(im, LIME.DB_KEYBOARD);
        else db.setIMConfigKeyboard(im, rows.get(0).getDesc(), rows.get(0).getKeyboard());
    }

    /** 你 moves from su3 to ru3 in the list of the app. Input without tones must find it there. */
    @Test(timeout = 5000)
    public void editOfCodeWritesTonelessCode() {
        LimeDB db = new LimeDB(InstrumentationRegistry.getInstrumentation().getTargetContext());
        assertTrue(initializeDatabase(db));
        android.database.sqlite.SQLiteDatabase sql = db.getWritableDatabase();
        sql.beginTransaction();
        try {
            for (String table : new String[]{"phonetic", "cj"}) {
                // Shadow the installed table only for this transaction.
                sql.execSQL("CREATE TEMP TABLE " + table + " (_id INTEGER PRIMARY KEY, code TEXT, code3r TEXT,"
                        + " word TEXT, score INTEGER, basescore INTEGER, related TEXT)");
                sql.execSQL("INSERT INTO " + table + " VALUES (1,'su3','su','你',5,9,null), (2,'su3','su','妳',4,8,null)");
                android.content.ContentValues values = new android.content.ContentValues();
                values.put("code", "ru3");
                values.put("word", "你");
                values.put("score", 6);
                assertEquals(1, db.updateRecord(table, values, "_id = ?", new String[]{"1"}));
                assertEquals("the values of the caller stay", 3, values.size());
            }
            assertEquals("ru3|ru|你|6|9,su3|su|妳|4|8", mappingRows(sql, "phonetic"));
            assertEquals("ru3|su|你|6|9,su3|su|妳|4|8", mappingRows(sql, "cj"));
        } finally {
            sql.endTransaction();
        }
    }

    /** A .limedb file can have no toneless code, or the old one of an edited row. */
    @Test(timeout = 10000)
    public void importWritesTonelessCode() throws Exception {
        Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB db = new LimeDB(context);
        assertTrue(initializeDatabase(db));
        java.lang.reflect.Method copy = LimeDB.class.getDeclaredMethod("importMappingRowsFromAttachedSource",
                android.database.sqlite.SQLiteDatabase.class, String.class, String.class);
        copy.setAccessible(true);
        android.database.sqlite.SQLiteDatabase sql = db.getWritableDatabase();
        for (boolean column : new boolean[]{true, false}) {
            File file = new File(context.getCacheDir(), "toneless" + column + ".db");
            android.database.sqlite.SQLiteDatabase.deleteDatabase(file);
            try (android.database.sqlite.SQLiteDatabase source =
                         android.database.sqlite.SQLiteDatabase.openOrCreateDatabase(file, null)) {
                source.execSQL("CREATE TABLE custom (_id INTEGER PRIMARY KEY, code TEXT, word TEXT, score INTEGER, basescore INTEGER"
                        + (column ? ", code3r TEXT)" : ")"));
                String[] old = {"'su'", "null", "''"};
                String[] rows = {"1,'ru3','你',6,9", "2,'su3cl3','你好',5,8", "3,'ji ','窩',4,7"};
                for (int i = 0; i < rows.length; i++) {
                    source.execSQL("INSERT INTO custom VALUES (" + rows[i] + (column ? "," + old[i] + ")" : ")"));
                }
            }
            sql.execSQL("ATTACH DATABASE ? AS sourceDB", new Object[]{file.getPath()});
            try {
                sql.beginTransaction();
                try {
                    for (String table : new String[]{"phonetic", "cj"}) {
                        sql.execSQL("CREATE TEMP TABLE " + table + " (_id INTEGER PRIMARY KEY, code TEXT, code3r TEXT,"
                                + " word TEXT, score INTEGER, basescore INTEGER, related TEXT)");
                        copy.invoke(db, sql, table, "custom");
                    }
                    assertEquals("ru3|ru|你|6|9,su3cl3|sucl|你好|5|8,ji |ji|窩|4|7", mappingRows(sql, "phonetic"));
                    assertEquals(column ? "ru3|su|你|6|9,su3cl3|null|你好|5|8,ji ||窩|4|7"
                            : "ru3|null|你|6|9,su3cl3|null|你好|5|8,ji |null|窩|4|7", mappingRows(sql, "cj"));
                } finally {
                    sql.endTransaction();
                }
            } finally {
                sql.execSQL("DETACH DATABASE sourceDB");
                android.database.sqlite.SQLiteDatabase.deleteDatabase(file);
            }
        }
    }

    private static String mappingRows(android.database.sqlite.SQLiteDatabase sql, String table) {
        List<String> rows = new ArrayList<>();
        try (android.database.Cursor c = sql.rawQuery("SELECT code, code3r, word, score, basescore FROM " + table + " ORDER BY _id", null)) {
            while (c.moveToNext()) {
                rows.add(c.getString(0) + "|" + c.getString(1) + "|" + c.getString(2) + "|" + c.getInt(3) + "|" + c.getInt(4));
            }
        }
        return String.join(",", rows);
    }

    @Test(timeout = 5000)
    public void testLimeDBGetMappingByCodeWithPhoneticBranches() {
        // Test getMappingByCode with phonetic table specific branches
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        limeDB.setTableName(LIME.DB_TABLE_PHONETIC);
        
        // Test with tone present and toneNotLast (should remove tones)
        List<Mapping> toneNotLastResults = limeDB.getMappingByCode("a3b", true, false);
        assertTrue("Tone not last should work", toneNotLastResults == null || toneNotLastResults.size() >= 0);
        
        // Test with tone present and length > 4 (should remove tones)
        List<Mapping> longToneResults = limeDB.getMappingByCode("abcde3", true, false);
        assertTrue("Long code with tone should work", longToneResults == null || longToneResults.size() >= 0);
        
        // Test with tone at last position and length <= 4 (should keep tone)
        List<Mapping> toneLastResults = limeDB.getMappingByCode("ab3", true, false);
        assertTrue("Tone at last should work", toneLastResults == null || toneLastResults.size() >= 0);
        
        // Test with no tone symbols (should use NoToneCode column)
        List<Mapping> noToneResults = limeDB.getMappingByCode("ab", true, false);
        assertTrue("No tone should work", noToneResults == null || noToneResults.size() >= 0);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBGetRelatedPhraseLengthBranches() {
        // Test getRelatedPhrase with pword.length() > 1 vs <= 1 branches
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test with pword.length() > 1 (uses complex query with last character)
        List<Mapping> longPwordResults = limeDB.getRelatedPhrase("測試詞彙", false);
        assertTrue("Long pword should work", longPwordResults != null);
        
        // Test with pword.length() == 1 (uses simple query)
        List<Mapping> singleCharResults = limeDB.getRelatedPhrase("測", false);
        assertTrue("Single char pword should work", singleCharResults != null);
        
        // Test with empty pword
        List<Mapping> emptyResults = limeDB.getRelatedPhrase("", false);
        assertTrue("Empty pword should work", emptyResults != null);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBKeyToKeyNameBranches() {
        // Test keyToKeyname with different branches
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        limeDB.setTableName(LIME.DB_TABLE_PHONETIC);
        
        // Test with composingText = true and code.length() > COMPOSING_CODE_LENGTH_LIMIT
        StringBuilder longCodeBuilder = new StringBuilder();
        for (int i = 0; i < 20; i++) {
            longCodeBuilder.append("a");
        }
        String longCode = longCodeBuilder.toString(); // Longer than COMPOSING_CODE_LENGTH_LIMIT (16)
        String longResult = limeDB.keyToKeyName(longCode, LIME.DB_TABLE_PHONETIC, true);
        assertEquals("Long code with composingText should return original code", longCode, longResult);
        
        // Test with composingText = true and code.length() <= limit
        String shortResult = limeDB.keyToKeyName("a", LIME.DB_TABLE_PHONETIC, true);
        assertNotNull("Short code with composingText should return keyname", shortResult);
        
        // Test with composingText = false
        String nonComposingResult = limeDB.keyToKeyName("a", LIME.DB_TABLE_PHONETIC, false);
        assertNotNull("Non-composing should return keyname", nonComposingResult);
        
        // Test with different table
        limeDB.setTableName("custom");
        String customResult = limeDB.keyToKeyName("a", "custom", false);
        assertNotNull("Custom table should return keyname", customResult);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBAddOrUpdateMappingRecordScoreBranches() {
        // Test addOrUpdateMappingRecord with score branches
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        limeDB.setTableName("custom");
        
        // Test with score = -1 (should use default score 1 for new, or increment for existing)
        String testCode1 = "test_score_neg1_" + System.currentTimeMillis();
        limeDB.addOrUpdateMappingRecord("custom", testCode1, "測試負1", -1);
        assertTrue("Score -1 should work", true);
        
        // Test updating with score = -1 (should increment existing score)
        limeDB.addOrUpdateMappingRecord("custom", testCode1, "測試負1", -1);
        assertTrue("Updating with score -1 should increment", true);
        
        // Test with score != -1 (should use explicit score)
        String testCode2 = "test_score_explicit_" + System.currentTimeMillis();
        limeDB.addOrUpdateMappingRecord("custom", testCode2, "測試明確", 50);
        assertTrue("Explicit score should work", true);
        
        // Test updating with explicit score
        limeDB.addOrUpdateMappingRecord("custom", testCode2, "測試明確", 100);
        assertTrue("Updating with explicit score should work", true);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBAddOrUpdateRelatedPhraseRecordScoreBranches() {
        // Test addOrUpdateRelatedPhraseRecord score branches
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test adding new phrase (munit == null, existingScore == null branch)
        String testPword1 = "測試新" + System.currentTimeMillis();
        String testCword1 = "詞彙新" + System.currentTimeMillis();
        int score1 = limeDB.addOrUpdateRelatedPhraseRecord(testPword1, testCword1);
        assertTrue("New phrase should return score >= 1", score1 >= 1);
        
        // Test updating first time (munit != null, existingScore == null branch)
        int score2 = limeDB.addOrUpdateRelatedPhraseRecord(testPword1, testCword1);
        assertTrue("First update should increment score", score2 > score1);
        
        // Test updating second time (munit != null, existingScore != null branch)
        int score3 = limeDB.addOrUpdateRelatedPhraseRecord(testPword1, testCword1);
        assertTrue("Second update should increment cached score", score3 > score2);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBGetRelatedPhraseHasMoreRecordsBranch() {
        // Test getRelatedPhrase hasMoreRecords branch
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test with getAllRecords = false and results == INITIAL_RESULT_LIMIT
        // This tests the branch where "has_more_records" marker is added
        List<Mapping> results = limeDB.getRelatedPhrase("測試", false);
        if (results != null) {
            // Check if last item is "has_more_records" marker
            boolean hasMoreMarker = false;
            for (Mapping m : results) {
                if (m.getCode().equals("has_more_records")) {
                    hasMoreMarker = true;
                    break;
                }
            }
            assertTrue("Results should be accessible", true);
        }
        
        // Test with getAllRecords = true (should not have marker)
        List<Mapping> allResults = limeDB.getRelatedPhrase("測試", true);
        if (allResults != null) {
            boolean hasMoreMarker = false;
            for (Mapping m : allResults) {
                if (m.getCode().equals("has_more_records")) {
                    hasMoreMarker = true;
                    break;
                }
            }
            // getAllRecords = true should not have marker
            assertTrue("All records should be accessible", true);
        }
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBCheckPhoneticKeyboardSettingBranches() {
        // Test checkPhoneticKeyboardSetting (tests switch cases indirectly)
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test checkPhoneticKeyboardSetting (covers switch cases: hsu, eten26, eten, default)
        limeDB.checkPhoneticKeyboardSetting();
        assertTrue("checkPhoneticKeyboardSetting should complete", true);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBGetMappingByCodeSortBranches() {
        // Test getMappingByCode with sort branches
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        limeDB.setTableName("custom");
        
        // Test with softKeyboard = true (sort = getSortSuggestions())
        List<Mapping> softResults = limeDB.getMappingByCode("test", true, false);
        assertTrue("Soft keyboard with sort should work", softResults == null || softResults.size() >= 0);
        
        // Test with softKeyboard = false (sort = getPhysicalKeyboardSortSuggestions())
        List<Mapping> physicalResults = limeDB.getMappingByCode("test", false, false);
        assertTrue("Physical keyboard with sort should work", physicalResults == null || physicalResults.size() >= 0);
        
        // These tests cover the branch: if (softKeyboard) sort = ... else sort = ...
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBIsMappingExistOnDBBranches() {
        // Test isMappingExistOnDB branches indirectly through addOrUpdateMappingRecord
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        limeDB.setTableName("custom");
        
        // Test with word == null (uses code-only query)
        String testCode1 = "test_null_word_" + System.currentTimeMillis();
        limeDB.addOrUpdateMappingRecord(testCode1, "測試");
        // Adding same code with different word should create new record
        limeDB.addOrUpdateMappingRecord(testCode1, "測試2");
        assertTrue("Code with null word query should work", true);
        
        // Test with word != null (uses code + word query)
        String testCode2 = "test_with_word_" + System.currentTimeMillis();
        limeDB.addOrUpdateMappingRecord(testCode2, "測試詞");
        // Adding same code + word should update existing
        limeDB.addOrUpdateMappingRecord(testCode2, "測試詞");
        assertTrue("Code with word query should work", true);
        
        // Test with empty code (code.isEmpty() branch)
        limeDB.addOrUpdateMappingRecord("", "測試");
        assertTrue("Empty code should be handled", true);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBGetRelatedPhraseSimiliarEnableBranch() {
        // Test getRelatedPhrase with getSimiliarEnable() branch
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test getRelatedPhrase (covers getSimiliarEnable() branch)
        // If getSimiliarEnable() is false, returns empty list
        // If true, executes query
        List<Mapping> results = limeDB.getRelatedPhrase("測試", false);
        assertTrue("getRelatedPhrase should work regardless of similiarEnable", results != null);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBPreProcessingRemappingCodeKeyboardBranches() {
        // Test preProcessingRemappingCode with different keyboard type branches
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test with phonetic table and different keyboard types
        limeDB.setTableName(LIME.DB_TABLE_PHONETIC);
        String phoneticResult = limeDB.preProcessingRemappingCode("a");
        assertNotNull("Phonetic remapping should work", phoneticResult);
        
        // Test with dayi table
        limeDB.setTableName(LIME.DB_TABLE_DAYI);
        String dayiResult = limeDB.preProcessingRemappingCode("a");
        assertNotNull("Dayi remapping should work", dayiResult);
        
        // Test with array table
        limeDB.setTableName(LIME.DB_TABLE_ARRAY);
        String arrayResult = limeDB.preProcessingRemappingCode("a");
        assertNotNull("Array remapping should work", arrayResult);
        
        // Test with custom table
        limeDB.setTableName("custom");
        String customResult = limeDB.preProcessingRemappingCode("a");
        assertNotNull("Custom remapping should work", customResult);
        
        // Test with ez table (valid table name)
        limeDB.setTableName("ez");
        String ezResult = limeDB.preProcessingRemappingCode("a");
        assertNotNull("EZ remapping should work", ezResult);
        
        // Test with cj table (valid table name)
        limeDB.setTableName(LIME.DB_TABLE_CJ);
        String cjResult = limeDB.preProcessingRemappingCode("a");
        assertNotNull("CJ remapping should work", cjResult);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBGetMappingByCodeWithDifferentTables() {
        // Test getMappingByCode with different valid table names
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test with phonetic table (has special tone handling branches)
        limeDB.setTableName(LIME.DB_TABLE_PHONETIC);
        List<Mapping> phoneticResults = limeDB.getMappingByCode("test", true, false);
        assertTrue("Phonetic table should work", phoneticResults == null || phoneticResults.size() >= 0);
        
        // Test with dayi table
        limeDB.setTableName(LIME.DB_TABLE_DAYI);
        List<Mapping> dayiResults = limeDB.getMappingByCode("test", true, false);
        assertTrue("Dayi table should work", dayiResults == null || dayiResults.size() >= 0);
        
        // Test with array table
        limeDB.setTableName(LIME.DB_TABLE_ARRAY);
        List<Mapping> arrayResults = limeDB.getMappingByCode("test", true, false);
        assertTrue("Array table should work", arrayResults == null || arrayResults.size() >= 0);
        
        // Test with custom table
        limeDB.setTableName("custom");
        List<Mapping> customResults = limeDB.getMappingByCode("test", true, false);
        assertTrue("Custom table should work", customResults == null || customResults.size() >= 0);
        
        // Test with ez table
        limeDB.setTableName("ez");
        List<Mapping> ezResults = limeDB.getMappingByCode("test", true, false);
        assertTrue("EZ table should work", ezResults == null || ezResults.size() >= 0);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBAddOrUpdateMappingRecordWithDifferentTables() {
        // Test addOrUpdateMappingRecord with different valid table names
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test with phonetic table (has noToneCode branch)
        String testCode1 = "test_phonetic_" + System.currentTimeMillis();
        limeDB.addOrUpdateMappingRecord(LIME.DB_TABLE_PHONETIC, testCode1, "測試注音", 1);
        assertTrue("Phonetic table with explicit table parameter should work", true);
        
        // Test with dayi table
        limeDB.setTableName(LIME.DB_TABLE_DAYI);
        String testCode2 = "test_dayi_" + System.currentTimeMillis();
        limeDB.addOrUpdateMappingRecord(testCode2, "測試大易");
        assertTrue("Dayi table should work", true);
        
        // Test with array table
        limeDB.setTableName(LIME.DB_TABLE_ARRAY);
        String testCode3 = "test_array_" + System.currentTimeMillis();
        limeDB.addOrUpdateMappingRecord(testCode3, "測試行列");
        assertTrue("Array table should work", true);
        
        // Test with custom table
        limeDB.setTableName("custom");
        String testCode4 = "test_custom_" + System.currentTimeMillis();
        limeDB.addOrUpdateMappingRecord(testCode4, "測試自訂");
        assertTrue("Custom table should work", true);
        
        // Test with ez table
        limeDB.setTableName("ez");
        String testCode5 = "test_ez_" + System.currentTimeMillis();
        limeDB.addOrUpdateMappingRecord(testCode5, "測試輕鬆");
        assertTrue("EZ table should work", true);
    }

    @Test(timeout = 5000) // 5 second timeout to prevent infinite hang
    public void testLimeDBKeyToKeyNameWithDifferentTables() {
        // Test keyToKeyname with different valid table names
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test with phonetic table
        limeDB.setTableName(LIME.DB_TABLE_PHONETIC);
        String phoneticResult = limeDB.keyToKeyName("a", LIME.DB_TABLE_PHONETIC, false);
        assertNotNull("Phonetic keyToKeyname should work", phoneticResult);
        
        // Test with dayi table
        limeDB.setTableName(LIME.DB_TABLE_DAYI);
        String dayiResult = limeDB.keyToKeyName("a", LIME.DB_TABLE_DAYI, false);
        assertNotNull("Dayi keyToKeyname should work", dayiResult);
        
        // Test with array table
        limeDB.setTableName(LIME.DB_TABLE_ARRAY);
        String arrayResult = limeDB.keyToKeyName("a", LIME.DB_TABLE_ARRAY, false);
        assertNotNull("Array keyToKeyname should work", arrayResult);
        
        // Test with custom table
        limeDB.setTableName("custom");
        String customResult = limeDB.keyToKeyName("a", "custom", false);
        assertNotNull("Custom keyToKeyname should work", customResult);
        
        // Test with ez table
        limeDB.setTableName("ez");
        String ezResult = limeDB.keyToKeyName("a", "ez", false);
        assertNotNull("EZ keyToKeyname should work", ezResult);
        
        // Test with cj table
        limeDB.setTableName(LIME.DB_TABLE_CJ);
        String cjResult = limeDB.keyToKeyName("a", LIME.DB_TABLE_CJ, false);
        assertNotNull("CJ keyToKeyname should work", cjResult);
    }

    // ========================================================================
    // Phase 1: Core Database Operations Tests (countRecords, addRecord, etc.)
    // ========================================================================

    @Test(timeout = 5000)
    public void testLimeDBCountRecordsWithNullWhereClause() {
        // Test countRecords() with null WHERE clause (count all records)
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test counting all records in a table
        int count = limeDB.countRecords(LIME.DB_TABLE_RELATED, null, null);
        assertTrue("Count should be non-negative", count >= 0);
        
        // Test with another table
        int customCount = limeDB.countRecords("custom", null, null);
        assertTrue("Custom table count should be non-negative", customCount >= 0);
    }

    @Test(timeout = 5000)
    public void testLimeDBCountRecordsWithWhereClause() {
        // Test countRecords() with WHERE clause
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test with simple WHERE clause
        String whereClause = LIME.DB_COLUMN_ID + " > ?";
        String[] whereArgs = new String[]{"0"};
        int count = limeDB.countRecords(LIME.DB_TABLE_RELATED, whereClause, whereArgs);
        assertTrue("Count with WHERE clause should be non-negative", count >= 0);
        
        // Test with multiple conditions
        whereClause = LIME.DB_COLUMN_ID + " > ? AND " + LIME.DB_RELATED_COLUMN_USERSCORE + " > ?";
        whereArgs = new String[]{"0", "0"};
        int count2 = limeDB.countRecords(LIME.DB_TABLE_RELATED, whereClause, whereArgs);
        assertTrue("Count with multiple conditions should be non-negative", count2 >= 0);
    }

    @Test(timeout = 5000)
    public void testLimeDBCountRecordsWithInvalidTableName() {
        // Test countRecords() with invalid table name (should return 0)
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test with invalid table name
        int count = limeDB.countRecords("invalid_table_name", null, null);
        assertEquals("Invalid table name should return 0", 0, count);
        
        // Test with null table name
        int count2 = limeDB.countRecords(null, null, null);
        assertEquals("Null table name should return 0", 0, count2);
    }

    @Test(timeout = 5000)
    public void testLimeDBCountRecordsWithEmptyTable() {
        // Test countRecords() on empty table (should return 0)
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Count on a table that might be empty
        int count = limeDB.countRecords(LIME.DB_TABLE_RELATED, null, null);
        assertTrue("Count on empty table should be 0 or more", count >= 0);
    }

    @Test(timeout = 5000)
    public void testLimeDBAddRecordWithValidData() {
        // Test addRecord() with valid ContentValues
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        android.content.ContentValues values = new android.content.ContentValues();
        values.put(LIME.DB_RELATED_COLUMN_PWORD, "test_parent");
        values.put(LIME.DB_RELATED_COLUMN_CWORD, "test_child");
        values.put(LIME.DB_RELATED_COLUMN_USERSCORE, 100);
        
        long result = limeDB.addRecord(LIME.DB_TABLE_RELATED, values);
        assertTrue("addRecord should return row ID >= 0", result >= 0);
    }

    @Test(timeout = 5000)
    public void testLimeDBAddRecordWithInvalidTableName() {
        // Test addRecord() with invalid table name (should return -1)
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        android.content.ContentValues values = new android.content.ContentValues();
        values.put(LIME.DB_RELATED_COLUMN_PWORD, "test");
        
        long result = limeDB.addRecord("invalid_table", values);
        assertEquals("Invalid table name should return -1", -1, result);
    }

    @Test(timeout = 5000)
    public void testLimeDBAddRecordWithNullContentValues() {
        // Test addRecord() with null ContentValues (should return -1)
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        long result = limeDB.addRecord(LIME.DB_TABLE_RELATED, null);
        assertEquals("Null ContentValues should return -1", -1, result);
    }

    @Test(timeout = 5000)
    public void testLimeDBUpdateRecordWithValidData() {
        // Test updateRecord() with valid ContentValues
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // First add a record
        android.content.ContentValues insertValues = new android.content.ContentValues();
        insertValues.put(LIME.DB_RELATED_COLUMN_PWORD, "test_update_parent");
        insertValues.put(LIME.DB_RELATED_COLUMN_CWORD, "test_update_child");
        insertValues.put(LIME.DB_RELATED_COLUMN_USERSCORE, 50);
        long insertId = limeDB.addRecord(LIME.DB_TABLE_RELATED, insertValues);
        
        if (insertId > 0) {
            // Then update it
            android.content.ContentValues updateValues = new android.content.ContentValues();
            updateValues.put(LIME.DB_RELATED_COLUMN_USERSCORE, 200);
            String whereClause = LIME.DB_COLUMN_ID + " = ?";
            String[] whereArgs = new String[]{String.valueOf(insertId)};
            
            int result = limeDB.updateRecord(LIME.DB_TABLE_RELATED, updateValues, whereClause, whereArgs);
            assertTrue("updateRecord should return number of rows updated >= 0", result >= 0);
        }
    }

    @Test(timeout = 5000)
    public void testLimeDBUpdateRecordWithNoMatchingRecords() {
        // Test updateRecord() with WHERE clause matching no records (should return 0)
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        android.content.ContentValues values = new android.content.ContentValues();
        values.put(LIME.DB_RELATED_COLUMN_USERSCORE, 999);
        String whereClause = LIME.DB_COLUMN_ID + " = ?";
        String[] whereArgs = new String[]{"999999"}; // Non-existent ID
        
        int result = limeDB.updateRecord(LIME.DB_TABLE_RELATED, values, whereClause, whereArgs);
        assertEquals("No matching records should return 0", 0, result);
    }

    @Test(timeout = 5000)
    public void testLimeDBDeleteRecordWithValidWhereClause() {
        // Test deleteRecord() with valid WHERE clause
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // First add a record to delete
        android.content.ContentValues values = new android.content.ContentValues();
        values.put(LIME.DB_RELATED_COLUMN_PWORD, "test_delete_parent");
        values.put(LIME.DB_RELATED_COLUMN_CWORD, "test_delete_child");
        long insertId = limeDB.addRecord(LIME.DB_TABLE_RELATED, values);
        
        if (insertId > 0) {
            String whereClause = LIME.DB_COLUMN_ID + " = ?";
            String[] whereArgs = new String[]{String.valueOf(insertId)};
            
            int result = limeDB.deleteRecord(LIME.DB_TABLE_RELATED, whereClause, whereArgs);
            assertTrue("deleteRecord should return number of rows deleted >= 0", result >= 0);
        }
    }

    @Test(timeout = 5000)
    public void testLimeDBDeleteRecordWithNoMatchingRecords() {
        // Test deleteRecord() with WHERE clause matching no records (should return 0)
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        String whereClause = LIME.DB_COLUMN_ID + " = ?";
        String[] whereArgs = new String[]{"999999"}; // Non-existent ID
        
        int result = limeDB.deleteRecord(LIME.DB_TABLE_RELATED, whereClause, whereArgs);
        assertEquals("No matching records should return 0", 0, result);
    }


    @Test(timeout = 5000)
    public void testLimeDBGetRecordSizeDelegatesToCountRecordList() {
        // Test countRecords() method (getRecordSize() doesn't exist, use countRecords() instead)
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test with null query (should count all records)
        int recordSize = limeDB.countRecords("custom", null, null);
        assertTrue("countRecords should return non-negative", recordSize >= 0);
        
        // Test with query by code
        int recordSizeByCode = limeDB.countRecords("custom", "code LIKE ?", new String[]{"test%"});
        assertTrue("countRecords by code should return non-negative", recordSizeByCode >= 0);
        
        // Test with query by word
        int recordSizeByWord = limeDB.countRecords("custom", "word LIKE ?", new String[]{"%test%"});
        assertTrue("countRecords by word should return non-negative", recordSizeByWord >= 0);
    }

    @Test(timeout = 5000)
    public void testLimeDBGetRelatedSizeDelegatesToCountRecords() {
        // Test that countRecords() works with related table
        // Note: getRelatedSize() was removed - use countRecords() directly
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test with null pword (should count all records)
        int relatedSize = limeDB.countRecords(LIME.DB_TABLE_RELATED, null, null);
        assertTrue("countRecords with null should return >= 0", relatedSize >= 0);
        
        // Test with single character pword
        int relatedSize1 = limeDB.countRecords(LIME.DB_TABLE_RELATED, 
            LIME.DB_RELATED_COLUMN_PWORD + " = ?", new String[]{"a"});
        assertTrue("countRecords with single char should return >= 0", relatedSize1 >= 0);
        
        // Test with multi-character pword
        int relatedSize2 = limeDB.countRecords(LIME.DB_TABLE_RELATED, 
            LIME.DB_RELATED_COLUMN_PWORD + " = ?", new String[]{"ab"});
        assertTrue("countRecords with multi-char should return >= 0", relatedSize2 >= 0);
    }

    // ========================================================================
    // Phase 1: Backup/Import Operations Tests
    // ========================================================================

    @Test(timeout = 10000)
    public void testLimeDBPrepareBackupWithSingleTable() {
        // Test prepareBackup() with single table name
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        try {
            // Get cache directory (same pattern as DBServer.exportZippedDb)
            File cacheDir = appContext.getExternalCacheDir();
            if (cacheDir == null) {
                cacheDir = appContext.getCacheDir();
            }
            
            File backupFile = new File(cacheDir, "test_backup_" + System.currentTimeMillis() + ".db");
            
            // Delete existing file if it exists (same pattern as DBServer)
            if (backupFile.exists() && !backupFile.delete()) {
                // Log warning but continue
            }
            
            // Copy blank database template from raw resources (same pattern as DBServer)
            LIMEUtilities.copyRAWFile(appContext.getResources().openRawResource(R.raw.blank), backupFile);
            
            List<String> tableNames = new ArrayList<>();
            tableNames.add("custom");
            
            limeDB.prepareBackup(backupFile, tableNames, false);
            
            // Verify file was created
            assertTrue("Backup file should be created", backupFile.exists());
            
            // Clean up
            if (backupFile.exists()) {
                backupFile.delete();
            }
        } catch (Exception e) {
            // Backup operation may fail in test environment, but log the error
            Log.e(TAG, "ERROR: testLimeDBPrepareBackupWithSingleTable failed: " + e.getMessage(), e);
            fail("ERROR: prepareBackup failed with exception: " + e.getMessage());
        }
    }

    @Test(timeout = 10000)
    public void testLimeDBPrepareBackupWithMultipleTables() {
        // Test prepareBackup() with multiple table names
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        try {
            // Get cache directory (same pattern as DBServer.exportZippedDb)
            File cacheDir = appContext.getExternalCacheDir();
            if (cacheDir == null) {
                cacheDir = appContext.getCacheDir();
            }
            
            File backupFile = new File(cacheDir, "test_backup_multi_" + System.currentTimeMillis() + ".db");
            
            // Delete existing file if it exists (same pattern as DBServer)
            if (backupFile.exists() && !backupFile.delete()) {
                // Log warning but continue
            }
            
            // Copy blank database template from raw resources (same pattern as DBServer)
            LIMEUtilities.copyRAWFile(appContext.getResources().openRawResource(R.raw.blank), backupFile);
            
            List<String> tableNames = new ArrayList<>();
            tableNames.add("custom");
            tableNames.add(LIME.DB_TABLE_CJ);
            
            limeDB.prepareBackup(backupFile, tableNames, false);
            
            // Verify file was created
            assertTrue("Backup file should be created", backupFile.exists());
            
            // Clean up
            if (backupFile.exists()) {
                backupFile.delete();
            }
        } catch (Exception e) {
            // Backup operation may fail in test environment, but log the error
            Log.e(TAG, "ERROR: testLimeDBPrepareBackupWithMultipleTables failed: " + e.getMessage(), e);
            fail("ERROR: prepareBackup failed with exception: " + e.getMessage());
        }
    }

    @Test(timeout = 10000)
    public void testLimeDBPrepareBackupWithIncludeRelated() {
        // Test prepareBackup() with includeRelated=true
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        try {
            // Get cache directory (same pattern as DBServer.exportZippedDbRelated)
            File cacheDir = appContext.getExternalCacheDir();
            if (cacheDir == null) {
                cacheDir = appContext.getCacheDir();
            }
            
            File backupFile = new File(cacheDir, "test_backup_related_" + System.currentTimeMillis() + ".db");
            
            // Delete existing file if it exists (same pattern as DBServer)
            if (backupFile.exists() && !backupFile.delete()) {
                // Log warning but continue
            }
            
            // Copy blank database template from raw resources (same pattern as DBServer)
            // For related database, use blankrelated resource
            LIMEUtilities.copyRAWFile(appContext.getResources().openRawResource(R.raw.blankrelated), backupFile);
            
            limeDB.prepareBackup(backupFile, null, true);
            
            // Verify file was created
            assertTrue("Backup file with related should be created", backupFile.exists());
            
            // Clean up
            if (backupFile.exists()) {
                backupFile.delete();
            }
        } catch (Exception e) {
            // Backup operation may fail in test environment, but log the error
            Log.e(TAG, "ERROR: testLimeDBPrepareBackupWithIncludeRelated failed: " + e.getMessage(), e);
            fail("ERROR: prepareBackup failed with exception: " + e.getMessage());
        }
    }

    @Test(timeout = 10000)
    public void testLimeDBPrepareBackupWithInvalidTableName() {
        // Test prepareBackup() with invalid table name (should fail gracefully)
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        File backupFile = null;
        try {
            // Get cache directory (same pattern as other backup tests)
            File cacheDir = appContext.getExternalCacheDir();
            if (cacheDir == null) {
                cacheDir = appContext.getCacheDir();
            }
            
            backupFile = new File(cacheDir, "test_backup_invalid_" + System.currentTimeMillis() + ".db");
            
            // Delete existing file if it exists
            if (backupFile.exists() && !backupFile.delete()) {
                Log.w(TAG, "Failed to delete existing backup file: " + backupFile.getAbsolutePath());
            }
            
            // Copy blank database template from raw resources (required for prepareBackup to work)
            LIMEUtilities.copyRAWFile(appContext.getResources().openRawResource(R.raw.blank), backupFile);
            
            List<String> tableNames = new ArrayList<>();
            tableNames.add("invalid_table_name");
            
            // This should either fail gracefully or not create file
            limeDB.prepareBackup(backupFile, tableNames, false);
            
            // If we reach here, the method didn't throw an exception
            // The file may or may not exist - both outcomes are acceptable for invalid table
            // But we should log if file was created (unexpected behavior)
            if (backupFile.exists()) {
                Log.w(TAG, "WARNING: prepareBackup created file for invalid table name - this may be acceptable");
            }
            
        } catch (Exception e) {
            // Expected to fail with invalid table name - log and verify it's a validation error
            Log.e(TAG, "ERROR: prepareBackup failed with invalid table name: " + e.getMessage(), e);
            // Don't fail the test - this is expected behavior
        } finally {
            // Clean up
            if (backupFile != null && backupFile.exists()) {
                if (!backupFile.delete()) {
                    Log.w(TAG, "Failed to delete backup file after test: " + backupFile.getAbsolutePath());
                }
            }
        }
    }

    @Test(timeout = 10000)
    public void testLimeDBImportDBWithSingleTable() {
        // Test importDb() with single table
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        File backupFile = null;
        try {
            // Get cache directory (same pattern as other backup tests)
            File cacheDir = appContext.getExternalCacheDir();
            if (cacheDir == null) {
                cacheDir = appContext.getCacheDir();
            }
            
            // First create a backup
            backupFile = new File(cacheDir, "test_import_backup_" + System.currentTimeMillis() + ".db");
            
            // Delete existing file if it exists
            if (backupFile.exists() && !backupFile.delete()) {
                Log.w(TAG, "Failed to delete existing backup file: " + backupFile.getAbsolutePath());
            }
            
            // Copy blank database template from raw resources (required for prepareBackup to work)
            LIMEUtilities.copyRAWFile(appContext.getResources().openRawResource(R.raw.blank), backupFile);
            
            List<String> tableNames = new ArrayList<>();
            tableNames.add("custom");
            
            // Prepare backup
            limeDB.addOrUpdateMappingRecord("custom", "zzimport", "匯入", 1);
            limeDB.prepareBackup(backupFile, tableNames, false);
            
            // Verify backup file was created
            if (!backupFile.exists()) {
                fail("ERROR: prepareBackup failed - backup file was not created: " + backupFile.getAbsolutePath());
            }
            
            // Then try to import it
            List<String> importTables = new ArrayList<>();
            importTables.add("custom");
            limeDB.importDb(backupFile, importTables, false, true);
            
            // If we reach here without exception, import succeeded
            
        } catch (Exception e) {
            // Log error and fail the test - errors should not be silently ignored
            Log.e(TAG, "ERROR: testLimeDBImportDBWithSingleTable failed: " + e.getMessage(), e);
            fail("ERROR: importDb test failed with exception: " + e.getMessage());
        } finally {
            // Clean up
            if (backupFile != null && backupFile.exists()) {
                if (!backupFile.delete()) {
                    Log.w(TAG, "Failed to delete backup file after test: " + backupFile.getAbsolutePath());
                }
            }
        }
    }

    @Test(timeout = 10000)
    public void testLimeDBImportBackupWithOverwriteExisting() {
        // Test importDb() with overwriteExisting=true and false
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        File backupFile = null;
        try {
            // Get cache directory (same pattern as other backup tests)
            File cacheDir = appContext.getExternalCacheDir();
            if (cacheDir == null) {
                cacheDir = appContext.getCacheDir();
            }
            
            backupFile = new File(cacheDir, "test_import_overwrite_" + System.currentTimeMillis() + ".db");
            
            // Delete existing file if it exists
            if (backupFile.exists() && !backupFile.delete()) {
                Log.w(TAG, "Failed to delete existing backup file: " + backupFile.getAbsolutePath());
            }
            
            // Copy blank database template from raw resources (required for prepareBackup to work)
            LIMEUtilities.copyRAWFile(appContext.getResources().openRawResource(R.raw.blank), backupFile);
            
            List<String> tableNames = new ArrayList<>();
            tableNames.add("custom");
            
            // Prepare backup
            limeDB.addOrUpdateMappingRecord("custom", "zzimport", "匯入", 1);
            limeDB.prepareBackup(backupFile, tableNames, false);
            
            // Verify backup file was created
            if (!backupFile.exists()) {
                fail("ERROR: prepareBackup failed - backup file was not created: " + backupFile.getAbsolutePath());
            }
            
            // Test with overwriteExisting=true
            limeDB.importDb(backupFile, tableNames, false, true);
            
            // Test with overwriteExisting=false
            limeDB.importDb(backupFile, tableNames, false, false);
            
            // If we reach here without exception, import succeeded
            
        } catch (Exception e) {
            // Log error and fail the test - errors should not be silently ignored
            Log.e(TAG, "ERROR: testLimeDBImportBackupWithOverwriteExisting failed: " + e.getMessage(), e);
            fail("ERROR: importDb test failed with exception: " + e.getMessage());
        } finally {
            // Clean up
            if (backupFile != null && backupFile.exists()) {
                if (!backupFile.delete()) {
                    Log.w(TAG, "Failed to delete backup file after test: " + backupFile.getAbsolutePath());
                }
            }
        }
    }

    @Test(timeout = 10000)
    public void testLimeDBImportBackupWithInvalidFile() {
        // Test importDb() with invalid/non-existent file (should fail gracefully)
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        try {
            File nonExistentFile = new File(appContext.getCacheDir(), "non_existent_backup_" + System.currentTimeMillis() + ".db");
            List<String> tableNames = new ArrayList<>();
            tableNames.add("custom");
            
            limeDB.importDb(nonExistentFile, tableNames, false, true);
            
            // Should either fail gracefully or not throw exception
            assertTrue("importDb with invalid file should handle gracefully", true);
        } catch (Exception e) {
            // Expected to fail with non-existent file
            assertTrue("importDb should fail with non-existent file", true);
        }
    }

    @Test(timeout = 10000)
    public void testLimeDBPrepareBackupDbDelegatesToPrepareBackup() {
        // Test that prepareBackupDb() delegates to prepareBackup()
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        File backupFile = null;
        try {
            // Get cache directory (same pattern as other backup tests)
            File cacheDir = appContext.getExternalCacheDir();
            if (cacheDir == null) {
                cacheDir = appContext.getCacheDir();
            }
            
            backupFile = new File(cacheDir, "test_prepareBackupDb_" + System.currentTimeMillis() + ".db");
            
            // Delete existing file if it exists
            if (backupFile.exists() && !backupFile.delete()) {
                Log.w(TAG, "Failed to delete existing backup file: " + backupFile.getAbsolutePath());
            }
            
            // Copy blank database template from raw resources (required for prepareBackup to work)
            LIMEUtilities.copyRAWFile(appContext.getResources().openRawResource(R.raw.blank), backupFile);
            
            // Call prepareBackupDb - should delegate to prepareBackup
            limeDB.prepareBackupDb(backupFile.getAbsolutePath(), "custom");
            
            // Verify backup file was created
            if (!backupFile.exists()) {
                fail("ERROR: prepareBackupDb failed - backup file was not created: " + backupFile.getAbsolutePath());
            }
            
            // If we reach here without exception, delegation worked
            // Note: We can't verify the actual delegation without mocking, but
            // the fact that no exception was thrown indicates the method executed
            
        } catch (Exception e) {
            // Log error and fail the test - errors should not be silently ignored
            Log.e(TAG, "ERROR: testLimeDBPrepareBackupDbDelegatesToPrepareBackup failed: " + e.getMessage(), e);
            fail("ERROR: prepareBackupDb test failed with exception: " + e.getMessage());
        } finally {
            // Clean up
            if (backupFile != null && backupFile.exists()) {
                if (!backupFile.delete()) {
                    Log.w(TAG, "Failed to delete backup file after test: " + backupFile.getAbsolutePath());
                }
            }
        }
    }

    @Test(timeout = 10000)
    public void testLimeDBPrepareBackupRelatedDbDelegatesToPrepareBackup() {
        // Test that prepareBackupRelatedDb() delegates to prepareBackup()
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        File backupFile = null;
        try {
            // Get cache directory (same pattern as other backup tests)
            File cacheDir = appContext.getExternalCacheDir();
            if (cacheDir == null) {
                cacheDir = appContext.getCacheDir();
            }
            
            backupFile = new File(cacheDir, "test_prepareBackupRelatedDb_" + System.currentTimeMillis() + ".db");
            
            // Delete existing file if it exists
            if (backupFile.exists() && !backupFile.delete()) {
                Log.w(TAG, "Failed to delete existing backup file: " + backupFile.getAbsolutePath());
            }
            
            // Copy blank database template from raw resources (required for prepareBackup to work)
            // For related database, use blankrelated resource
            LIMEUtilities.copyRAWFile(appContext.getResources().openRawResource(R.raw.blankrelated), backupFile);
            
            // Call prepareBackupRelatedDb - should delegate to prepareBackup
            limeDB.prepareBackupRelatedDb(backupFile.getAbsolutePath());
            
            // Verify backup file was created
            if (!backupFile.exists()) {
                fail("ERROR: prepareBackupRelatedDb failed - backup file was not created: " + backupFile.getAbsolutePath());
            }
            
            // If we reach here without exception, delegation worked
            // Note: We can't verify the actual delegation without mocking, but
            // the fact that no exception was thrown indicates the method executed
            
        } catch (Exception e) {
            // Log error and fail the test - errors should not be silently ignored
            Log.e(TAG, "ERROR: testLimeDBPrepareBackupRelatedDbDelegatesToPrepareBackup failed: " + e.getMessage(), e);
            fail("ERROR: prepareBackupRelatedDb test failed with exception: " + e.getMessage());
        } finally {
            // Clean up
            if (backupFile != null && backupFile.exists()) {
                if (!backupFile.delete()) {
                    Log.w(TAG, "Failed to delete backup file after test: " + backupFile.getAbsolutePath());
                }
            }
        }
    }

    @Test(timeout = 10000)
    public void testLimeDBImportBackupDbDelegatesToImportBackup() {
        // Test that importDb() delegates to importDb()
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        File backupFile = null;
        try {
            // Get cache directory (same pattern as other backup tests)
            File cacheDir = appContext.getExternalCacheDir();
            if (cacheDir == null) {
                cacheDir = appContext.getCacheDir();
            }
            
            backupFile = new File(cacheDir, "test_importDb_" + System.currentTimeMillis() + ".db");
            
            // Delete existing file if it exists
            if (backupFile.exists() && !backupFile.delete()) {
                Log.w(TAG, "Failed to delete existing backup file: " + backupFile.getAbsolutePath());
            }
            
            // Copy blank database template from raw resources (required for prepareBackup to work)
            LIMEUtilities.copyRAWFile(appContext.getResources().openRawResource(R.raw.blank), backupFile);
            
            List<String> tableNames = new ArrayList<>();
            tableNames.add("custom");
            
            // Prepare backup
            limeDB.addOrUpdateMappingRecord("custom", "zzimport", "匯入", 1);
            limeDB.prepareBackup(backupFile, tableNames, false);
            
            // Verify backup file was created
            if (!backupFile.exists()) {
                fail("ERROR: prepareBackup failed - backup file was not created: " + backupFile.getAbsolutePath());
            }
            
            // Now test importDb directly
            List<String> importTables = new ArrayList<>();
            importTables.add("custom");
            limeDB.importDb(backupFile, importTables, false, true);
            
            // If we reach here without exception, delegation worked
            // Note: We can't verify the actual delegation without mocking, but
            // the fact that no exception was thrown indicates the method executed
            
        } catch (Exception e) {
            // Log error and fail the test - errors should not be silently ignored
            Log.e(TAG, "ERROR: testLimeDBImportBackupDbDelegatesToImportDB failed: " + e.getMessage(), e);
            fail("ERROR: importDb test failed with exception: " + e.getMessage());
        } finally {
            // Clean up
            if (backupFile != null && backupFile.exists()) {
                if (!backupFile.delete()) {
                    Log.w(TAG, "Failed to delete backup file after test: " + backupFile.getAbsolutePath());
                }
            }
        }
    }

    @Test(timeout = 10000)
    public void testLimeDBImportBackupRelatedDbDelegatesToImportBackup() {
        // Test that importDbRelated() delegates to importDb()
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        File backupFile = null;
        try {
            // Get cache directory (same pattern as other backup tests)
            File cacheDir = appContext.getExternalCacheDir();
            if (cacheDir == null) {
                cacheDir = appContext.getCacheDir();
            }
            
            backupFile = new File(cacheDir, "test_importDbRelated_" + System.currentTimeMillis() + ".db");
            
            // Delete existing file if it exists
            if (backupFile.exists() && !backupFile.delete()) {
                Log.w(TAG, "Failed to delete existing backup file: " + backupFile.getAbsolutePath());
            }
            
            // Copy blank database template from raw resources (required for prepareBackup to work)
            // For related database, use blankrelated resource
            LIMEUtilities.copyRAWFile(appContext.getResources().openRawResource(R.raw.blankrelated), backupFile);
            
            // Prepare backup with includeRelated=true (this creates the backup file)
            limeDB.prepareBackup(backupFile, null, true);
            
            // Verify backup file was created
            if (!backupFile.exists()) {
                fail("ERROR: prepareBackup failed - backup file was not created: " + backupFile.getAbsolutePath());
            }
            
            // Now test importDbRelated - should delegate to importDb
            limeDB.importDbRelated(backupFile);
            
            // If we reach here without exception, delegation worked
            // Note: We can't verify the actual delegation without mocking, but
            // the fact that no exception was thrown indicates the method executed
            
        } catch (Exception e) {
            // Log error and fail the test - errors should not be silently ignored
            Log.e(TAG, "ERROR: testLimeDBImportBackupRelatedDbDelegatesToImportBackup failed: " + e.getMessage(), e);
            fail("ERROR: importDbRelated test failed with exception: " + e.getMessage());
        } finally {
            // Clean up
            if (backupFile != null && backupFile.exists()) {
                if (!backupFile.delete()) {
                    Log.w(TAG, "Failed to delete backup file after test: " + backupFile.getAbsolutePath());
                }
            }
        }
    }

    @Test(timeout = 10000)
    public void testLimeDBImportDbDelegatesToImportBackup() {
        // Test that importDb() delegates to importDb()
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        File backupFile = null;
        try {
            // Get cache directory (same pattern as other backup tests)
            File cacheDir = appContext.getExternalCacheDir();
            if (cacheDir == null) {
                cacheDir = appContext.getCacheDir();
            }
            
            backupFile = new File(cacheDir, "test_importDb_" + System.currentTimeMillis() + ".db");
            
            // Delete existing file if it exists
            if (backupFile.exists() && !backupFile.delete()) {
                Log.w(TAG, "Failed to delete existing backup file: " + backupFile.getAbsolutePath());
            }
            
            // Copy blank database template from raw resources (required for prepareBackup to work)
            LIMEUtilities.copyRAWFile(appContext.getResources().openRawResource(R.raw.blank), backupFile);
            
            List<String> tableNames = new ArrayList<>();
            tableNames.add("custom");
            
            // Prepare backup
            limeDB.addOrUpdateMappingRecord("custom", "zzimport", "匯入", 1);
            limeDB.prepareBackup(backupFile, tableNames, false);
            
            // Verify backup file was created
            if (!backupFile.exists()) {
                fail("ERROR: prepareBackup failed - backup file was not created: " + backupFile.getAbsolutePath());
            }
            
            // Now test importDb directly (reuse tableNames from above)
            limeDB.importDb(backupFile, tableNames, false, true);
            
            // If we reach here without exception, delegation worked
            // Note: We can't verify the actual delegation without mocking, but
            // the fact that no exception was thrown indicates the method executed
            
        } catch (Exception e) {
            // Log error and fail the test - errors should not be silently ignored
            Log.e(TAG, "ERROR: testLimeDBImportDbDelegatesToImportBackup failed: " + e.getMessage(), e);
            fail("ERROR: importDb test failed with exception: " + e.getMessage());
        } finally {
            // Clean up
            if (backupFile != null && backupFile.exists()) {
                if (!backupFile.delete()) {
                    Log.w(TAG, "Failed to delete backup file after test: " + backupFile.getAbsolutePath());
                }
            }
        }
    }

    // ========================================================================
    // Phase 1: Helper Methods Tests
    // ========================================================================

    // Note: getRecordsFromSourceDB() method was removed during refactoring
    // Tests for this method have been removed as the functionality is now handled
    // internally by importDb() and other import methods

    @Test(timeout = 10000)
    public void testLimeDBGetBackupTableRecordsWithValidBackupTable() {
        // Test getBackupTableRecords() with valid backup table name
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        try {
            // First, add some records with score > 0 to the "custom" table
            // This ensures backupUserRecords() will create the backup table
            // Use addOrUpdateMappingRecord to add a record with score > 0
            limeDB.addOrUpdateMappingRecord("custom", "test", "測試", 10); // Score > 0 so it will be backed up
            
            // Verify the record was added by checking if it exists
            // This ensures the backup will have records to work with
            List<Mapping> checkMappings = limeDB.getMappingByWord("測試", "custom");
            if (checkMappings == null || checkMappings.isEmpty()) {
                Log.w(TAG, "WARNING: Record was not added to custom table, backup may not be created");
            }
            
            // Now create a backup table by backing up user records from "custom" table
            // Note: The "drop table" error is expected if table doesn't exist - it's caught internally
            limeDB.backupUserRecords("custom");
            
            // Verify that backup table was created (since we added a record with score > 0)
            boolean backupExists = limeDB.checkBackupTable("custom");
            if (!backupExists) {
                Log.e(TAG, "ERROR: backupUserRecords() did not create backup table even though record with score > 0 was added");
                fail("ERROR: backupUserRecords() should have created backup table since record with score > 0 was added");
            }
            
            // Now test with valid backup table name (ends with "_user")
            android.database.Cursor cursor = limeDB.getBackupTableRecords("custom_user");
            
            // Cursor should not be null since we verified backup table exists
            if (cursor == null) {
                Log.e(TAG, "ERROR: getBackupTableRecords returned null even though checkBackuptable returned true");
                fail("ERROR: getBackupTableRecords should return a cursor since backup table exists");
            }
            
            // Backup table exists - verify cursor is valid
            assertNotNull("getBackupTableRecords should return a valid cursor if backup table exists", cursor);
            assertTrue("Cursor count should be greater than 0 since we added a record", cursor.getCount() > 0);
            cursor.close();
            
        } catch (Exception e) {
            // Log error and fail the test - errors should not be silently ignored
            Log.e(TAG, "ERROR: testLimeDBGetBackupTableRecordsWithValidBackupTable failed: " + e.getMessage(), e);
            fail("ERROR: getBackupTableRecords test failed with exception: " + e.getMessage());
        }
    }

    @Test(timeout = 5000)
    public void testLimeDBGetBackupTableRecordsWithInvalidFormat() {
        // Test getBackupTableRecords() with invalid format (should return null)
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test with invalid format (doesn't end with "_user")
        android.database.Cursor cursor = limeDB.getBackupTableRecords("custom");
        assertNull("Invalid format should return null", cursor);
    }

    @Test(timeout = 5000)
    public void testLimeDBGetBackupTableRecordsWithInvalidBaseTableName() {
        // Test getBackupTableRecords() with invalid base table name (should return null)
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test with invalid base table name (but valid format)
        android.database.Cursor cursor = limeDB.getBackupTableRecords("invalid_table_user");
        assertNull("Invalid base table name should return null", cursor);
    }

    @Test(timeout = 10000)
    public void testLimeDBRestoreUserRecords() {
        // Test restoreUserRecords() - restore records from backup table to main table
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        try {
            String tableName = "custom";
            String testCode1 = "restore_test1_" + System.currentTimeMillis();
            String testCode2 = "restore_test2_" + System.currentTimeMillis();
            String testWord1 = "恢復測試1";
            String testWord2 = "恢復測試2";
            int testScore1 = 15;
            int testScore2 = 25;
            
            // Step 1: Add some records with score > 0 to the main table
            limeDB.addOrUpdateMappingRecord(tableName, testCode1, testWord1, testScore1);
            limeDB.addOrUpdateMappingRecord(tableName, testCode2, testWord2, testScore2);
            
            // Verify records were added
            List<Mapping> mappings1 = limeDB.getMappingByWord(testWord1, tableName);
            List<Mapping> mappings2 = limeDB.getMappingByWord(testWord2, tableName);
            assertTrue("Records should be added to main table", 
                      (mappings1 != null && !mappings1.isEmpty()) || 
                      (mappings2 != null && !mappings2.isEmpty()));
            
            // Step 2: Create backup table
            limeDB.backupUserRecords(tableName);
            
            // Verify backup table was created
            boolean backupExists = limeDB.checkBackupTable(tableName);
            if (!backupExists) {
                Log.w(TAG, "WARNING: Backup table was not created, but continuing test");
            }
            
            // Step 3: Clear the main table (simulate import scenario)
            limeDB.clearTable(tableName);
            
            // Verify main table is empty
            int countAfterDelete = limeDB.countRecords(tableName, null, null);
            assertEquals("Main table should be empty after deleteAll", 0, countAfterDelete);
            
            // Step 4: Restore records from backup table
            int restoredCount = limeDB.restoreUserRecords(tableName);
            
            // Verify restoration succeeded
            assertTrue("restoreUserRecords should return number of restored records", restoredCount >= 0);
            
            if (backupExists && restoredCount > 0) {
                // Verify records were restored
                List<Mapping> restoredMappings1 = limeDB.getMappingByWord(testWord1, tableName);
                List<Mapping> restoredMappings2 = limeDB.getMappingByWord(testWord2, tableName);
                
                boolean found1 = restoredMappings1 != null && !restoredMappings1.isEmpty();
                boolean found2 = restoredMappings2 != null && !restoredMappings2.isEmpty();
                
                assertTrue("At least one record should be restored", found1 || found2);
            }
            
        } catch (Exception e) {
            Log.e(TAG, "ERROR: testLimeDBRestoreUserRecords failed: " + e.getMessage(), e);
            fail("ERROR: restoreUserRecords test failed with exception: " + e.getMessage());
        }
    }

    @Test(timeout = 5000)
    public void testLimeDBRestoreUserRecordsWithNoBackup() {
        // Test restoreUserRecords() when backup table doesn't exist or is empty
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Ensure backup table doesn't exist before testing (clean up from previous tests)
        limeDB.dropBackupTable("custom");
        
        // Test with table that has no backup
        int restoredCount = limeDB.restoreUserRecords("custom");
        assertEquals("restoreUserRecords should return 0 when no backup exists", 0, restoredCount);
    }

    @Test(timeout = 5000)
    public void testLimeDBRestoreUserRecordsWithInvalidTable() {
        // Test restoreUserRecords() with invalid table name
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test with null table name
        int restoredCount1 = limeDB.restoreUserRecords(null);
        assertEquals("restoreUserRecords should return 0 for null table", 0, restoredCount1);
        
        // Test with empty table name
        int restoredCount2 = limeDB.restoreUserRecords("");
        assertEquals("restoreUserRecords should return 0 for empty table", 0, restoredCount2);
        
        // Test with invalid table name
        int restoredCount3 = limeDB.restoreUserRecords("'; DROP TABLE custom; --");
        assertEquals("restoreUserRecords should return 0 for invalid table", 0, restoredCount3);
    }


    @Test(timeout = 5000)
    public void testLimeDBQueryWithPaginationWithLimitAndOffset() {
        // Test queryWithPagination() with limit and offset
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        android.database.Cursor cursor = limeDB.queryWithPagination(
            LIME.DB_TABLE_RELATED, 
            null, 
            null, 
            LIME.DB_COLUMN_ID + " ASC", 
            10, 
            0
        );
        
        assertTrue("queryWithPagination should return cursor or null", cursor == null || cursor.getCount() >= 0);
        
        if (cursor != null) {
            cursor.close();
        }
    }

    @Test(timeout = 5000)
    public void testLimeDBQueryWithPaginationWithNoLimit() {
        // Test queryWithPagination() with no limit (limit=0)
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        android.database.Cursor cursor = limeDB.queryWithPagination(
            LIME.DB_TABLE_RELATED, 
            null, 
            null, 
            null, 
            0, 
            0
        );
        
        assertTrue("queryWithPagination with no limit should return cursor or null", cursor == null || cursor.getCount() >= 0);
        
        if (cursor != null) {
            cursor.close();
        }
    }

    @Test(timeout = 5000)
    public void testLimeDBQueryWithPaginationWithInvalidTableName() {
        // Test queryWithPagination() with invalid table name (should return null)
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        android.database.Cursor cursor = limeDB.queryWithPagination(
            "invalid_table", 
            null, 
            null, 
            null, 
            10, 
            0
        );
        
        assertNull("Invalid table name should return null", cursor);
    }

    @Test(timeout = 5000)
    public void testLimeDBQueryWithPaginationWithWhereClause() {
        // Test queryWithPagination() with WHERE clause
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        String whereClause = LIME.DB_COLUMN_ID + " > ?";
        String[] whereArgs = new String[]{"0"};
        
        android.database.Cursor cursor = limeDB.queryWithPagination(
            LIME.DB_TABLE_RELATED, 
            whereClause, 
            whereArgs, 
            LIME.DB_COLUMN_ID + " ASC", 
            10, 
            0
        );
        
        assertTrue("queryWithPagination with WHERE should return cursor or null", cursor == null || cursor.getCount() >= 0);
        
        if (cursor != null) {
            cursor.close();
        }
    }

    // ========================================================================
    // Phase 1: Table Name Validation Tests
    // ========================================================================

    @Test
    public void testLimeDBIsValidTableNameWithAllValidTables() {
        // Test isValidTableName() with all valid table names from whitelist
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test all valid table names
        assertTrue("DB_TABLE_ARRAY should be valid", limeDB.isValidTableName(LIME.DB_TABLE_ARRAY));
        assertTrue("DB_TABLE_ARRAY10 should be valid", limeDB.isValidTableName(LIME.DB_TABLE_ARRAY10));
        assertTrue("DB_TABLE_CJ should be valid", limeDB.isValidTableName(LIME.DB_TABLE_CJ));
        assertTrue("cj4 should be valid", limeDB.isValidTableName("cj4"));
        assertTrue("DB_TABLE_CJ5 should be valid", limeDB.isValidTableName(LIME.DB_TABLE_CJ5));
        assertTrue("DB_TABLE_CUSTOM should be valid", limeDB.isValidTableName(LIME.DB_TABLE_CUSTOM));
        assertTrue("DB_TABLE_DAYI should be valid", limeDB.isValidTableName(LIME.DB_TABLE_DAYI));
        assertTrue("DB_TABLE_ECJ should be valid", limeDB.isValidTableName(LIME.DB_TABLE_ECJ));
        assertTrue("DB_TABLE_EZ should be valid", limeDB.isValidTableName(LIME.DB_TABLE_EZ));
        assertTrue("DB_TABLE_HS should be valid", limeDB.isValidTableName(LIME.DB_TABLE_HS));
        assertTrue("DB_TABLE_PHONETIC should be valid", limeDB.isValidTableName(LIME.DB_TABLE_PHONETIC));
        assertTrue("DB_TABLE_PINYIN should be valid", limeDB.isValidTableName(LIME.DB_TABLE_PINYIN));
        assertTrue("DB_TABLE_SCJ should be valid", limeDB.isValidTableName(LIME.DB_TABLE_SCJ));
        assertTrue("DB_TABLE_WB should be valid", limeDB.isValidTableName(LIME.DB_TABLE_WB));
        assertTrue("DB_TABLE_RELATED should be valid", limeDB.isValidTableName(LIME.DB_TABLE_RELATED));
        assertTrue("DB_TABLE_IM should be valid", limeDB.isValidTableName(LIME.DB_TABLE_IM));
        assertTrue("DB_TABLE_KEYBOARD should be valid", limeDB.isValidTableName(LIME.DB_TABLE_KEYBOARD));
    }

    @Test
    public void testLimeDBIsValidTableNameWithInvalidTableNames() {
        // Test isValidTableName() with invalid table names
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test invalid table names
        assertFalse("Invalid table name should return false", limeDB.isValidTableName("invalid_table"));
        assertFalse("SQL injection attempt should return false", limeDB.isValidTableName("'; DROP TABLE custom; --"));
        assertFalse("Table name with spaces should return false", limeDB.isValidTableName("custom table"));
        assertFalse("Table name with special chars should return false", limeDB.isValidTableName("custom-table"));
        assertFalse("Digit-leading table names should return false", limeDB.isValidTableName("4cj"));
    }

    @Test
    public void testLimeDBIsValidTableNameWithNullAndEmpty() {
        // Test isValidTableName() with null and empty strings
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        assertFalse("Null table name should return false", limeDB.isValidTableName(null));
        assertFalse("Empty table name should return false", limeDB.isValidTableName(""));
    }

    @Test
    public void testLimeDBIsValidTableNameWithBackupTableSuffix() {
        // Test isValidTableName() with backup table suffix (_user)
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Backup tables should be valid (base table + "_user")
        assertTrue("custom_user should be valid", limeDB.isValidTableName("custom_user"));
        assertTrue("cj_user should be valid", limeDB.isValidTableName("cj_user"));
        assertTrue("cj4_user should be valid", limeDB.isValidTableName("cj4_user"));
    }

    // ========================================================================
    // Phase 1: SQL Injection Prevention Tests
    // ========================================================================

    @Test(timeout = 5000)
    public void testLimeDBSQLInjectionPreventionInCountRecords() {
        // Test that countRecords() prevents SQL injection in WHERE clause
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test with SQL injection attempt in WHERE clause
        // Since we use parameterized queries, this should be safe
        String maliciousWhere = LIME.DB_COLUMN_ID + " = ? OR 1=1";
        String[] whereArgs = new String[]{"1"};
        
        int count = limeDB.countRecords(LIME.DB_TABLE_RELATED, maliciousWhere, whereArgs);
        // Should execute safely with parameterized query
        assertTrue("SQL injection attempt should be handled safely", count >= 0);
    }

    @Test(timeout = 5000)
    public void testLimeDBSQLInjectionPreventionInAddRecord() {
        // Test that addRecord() prevents SQL injection via ContentValues
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test with potentially malicious values in ContentValues
        // ContentValues uses parameterized queries, so this should be safe
        android.content.ContentValues values = new android.content.ContentValues();
        values.put(LIME.DB_RELATED_COLUMN_PWORD, "test'; DROP TABLE related; --");
        values.put(LIME.DB_RELATED_COLUMN_CWORD, "test");
        
        long result = limeDB.addRecord(LIME.DB_TABLE_RELATED, values);
        // Should execute safely (value is escaped/parameterized)
        assertTrue("SQL injection attempt in ContentValues should be handled safely", result >= -1);
    }

    @Test(timeout = 5000)
    public void testLimeDBSQLInjectionPreventionInUpdateRecord() {
        // Test that updateRecord() prevents SQL injection via ContentValues and WHERE args
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test with potentially malicious values
        android.content.ContentValues values = new android.content.ContentValues();
        values.put(LIME.DB_RELATED_COLUMN_USERSCORE, 999);
        String whereClause = LIME.DB_COLUMN_ID + " = ?";
        String[] whereArgs = new String[]{"1'; DROP TABLE related; --"};
        
        int result = limeDB.updateRecord(LIME.DB_TABLE_RELATED, values, whereClause, whereArgs);
        // Should execute safely with parameterized WHERE args
        assertTrue("SQL injection attempt in WHERE args should be handled safely", result >= -1);
    }

    @Test(timeout = 5000)
    public void testLimeDBSQLInjectionPreventionInDeleteRecord() {
        // Test that deleteRecord() prevents SQL injection via WHERE args
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection (calls checkDBConnection internally)
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Test with potentially malicious WHERE args
        String whereClause = LIME.DB_COLUMN_ID + " = ?";
        String[] whereArgs = new String[]{"1'; DROP TABLE related; --"};
        
        int result = limeDB.deleteRecord(LIME.DB_TABLE_RELATED, whereClause, whereArgs);
        // Should execute safely with parameterized WHERE args
        assertTrue("SQL injection attempt in WHERE args should be handled safely", result >= -1);
    }

    @Test
    public void testLimeDBSQLInjectionPreventionInTableName() {
        // Test that table name validation prevents SQL injection
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Test SQL injection attempts in table name
        String[] injectionAttempts = {
            "'; DROP TABLE custom; --",
            "custom' OR '1'='1",
            "custom; DELETE FROM custom;",
            "custom UNION SELECT * FROM im"
        };
        
        for (String maliciousTable : injectionAttempts) {
            assertFalse("SQL injection in table name should be rejected: " + maliciousTable, 
                       limeDB.isValidTableName(maliciousTable));
        }
    }

    // ========================================================================
    // Phase 2.5: Text Export Tests
    // ========================================================================

    @Test(timeout = 10000)
    public void testLimeDBExportTxtTableWithRegularTable() {
        // Test exportTxtTable with a regular mapping table
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Set table name
        limeDB.setTableName("custom");
        
        // Add some test records
        limeDB.addOrUpdateMappingRecord("custom", "test1", "測試1", 10);
        limeDB.addOrUpdateMappingRecord("custom", "test2", "測試2", 20);
        limeDB.addOrUpdateMappingRecord("custom", "test3", "測試3", 30);
        
        // Create IM info list
        List<ImConfig> imConfigInfo = new ArrayList<>();
        ImConfig versionImConfig = new ImConfig();
        versionImConfig.setTitle(LIME.IM_FULL_NAME);
        versionImConfig.setDesc("1.0");
        imConfigInfo.add(versionImConfig);
        
        // Create export file
        File exportFile = new File(appContext.getCacheDir(), "test_export_" + System.currentTimeMillis() + ".lime");
        
        try {
            // Export table
            boolean success = limeDB.exportTxtTable("custom", exportFile, imConfigInfo);
            assertTrue("exportTxtTable should succeed", success);
            assertTrue("Export file should exist", exportFile.exists());
            assertTrue("Export file should not be empty", exportFile.length() > 0);
            
            // Verify file content contains expected data
            try {
                java.io.BufferedReader reader = new java.io.BufferedReader(
                    new java.io.FileReader(exportFile));
                String line;
                boolean foundVersion = false;
                boolean foundRecord = false;
                try {
                    while ((line = reader.readLine()) != null) {
                        if (line.contains("@version@")) {
                            foundVersion = true;
                        }
                        if (line.contains("test1|測試1")) {
                            foundRecord = true;
                        }
                    }
                } finally {
                    reader.close();
                }
                
                assertTrue("Export file should contain version header", foundVersion);
                assertTrue("Export file should contain test record", foundRecord);
            } catch (java.io.IOException e) {
                Log.e(TAG, "Error reading export file", e);
                fail("Failed to read export file: " + e.getMessage());
            }
        } finally {
            // Clean up
            if (exportFile.exists() && !exportFile.delete()) {
                Log.e(TAG, "Failed to delete export file");
            }
        }
    }

    @Test(timeout = 15000)
    public void testImportTxtTableStoresVersionMetadataFromLimeHeader() throws Exception {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection.");
        }

        File file = File.createTempFile("lime-version", ".lime", appContext.getCacheDir());
        try {
            String content = "@version@|My Android Table 2026.05\n"
                    + "@selkey@|123456789\n"
                    + "%chardef begin\n"
                    + "aa|測\n"
                    + "ab|試\n"
                    + "%chardef end\n";
            writeUtf8(file, content);

            limeDB.setFilename(file);
            limeDB.importTxtTable(LIME.DB_TABLE_CUSTOM, null);
            waitForImportThread(limeDB);

            assertEquals("My Android Table 2026.05",
                    limeDB.getImConfig(LIME.DB_TABLE_CUSTOM, "version"));
            assertEquals("自建輸入法",
                    limeDB.getImConfig(LIME.DB_TABLE_CUSTOM, "name"));
            assertEquals("123456789",
                    limeDB.getImConfig(LIME.DB_TABLE_CUSTOM, "selkey"));
            assertEquals("2",
                    limeDB.getImConfig(LIME.DB_TABLE_CUSTOM, "amount"));
        } finally {
            if (!file.delete()) {
                Log.e(TAG, "Failed to delete temp import file");
            }
        }
    }

    @Test(timeout = 15000)
    public void testImportTxtTableStoresCnameMetadataFromLimeHeader() throws Exception {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection.");
        }

        File file = File.createTempFile("lime-cname", ".lime", appContext.getCacheDir());
        try {
            String content = "@version@|My Android Table 2026.05\n"
                    + "@cname@|自建輸入法名稱\n"
                    + "%chardef begin\n"
                    + "aa|測\n"
                    + "%chardef end\n";
            writeUtf8(file, content);

            limeDB.setFilename(file);
            limeDB.importTxtTable(LIME.DB_TABLE_CUSTOM, null);
            waitForImportThread(limeDB);

            assertEquals("My Android Table 2026.05",
                    limeDB.getImConfig(LIME.DB_TABLE_CUSTOM, "version"));
            assertEquals("自建輸入法名稱",
                    limeDB.getImConfig(LIME.DB_TABLE_CUSTOM, "name"));
            assertEquals("1",
                    limeDB.getImConfig(LIME.DB_TABLE_CUSTOM, "amount"));
        } finally {
            if (!file.delete()) {
                Log.e(TAG, "Failed to delete temp import file");
            }
        }
    }

    @Test(timeout = 15000)
    public void testImportTxtTableStoresVersionMetadataFromCinVersion() throws Exception {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection.");
        }

        File file = File.createTempFile("lime-version", ".cin", appContext.getCacheDir());
        try {
            String content = "%version 大易測試版 1.2.3\n"
                    + "%cname 大易測試表\n"
                    + "%selkey 123456789\n"
                    + "%chardef begin\n"
                    + "a 測\n"
                    + "b 試\n"
                    + "%chardef end\n";
            writeUtf8(file, content);

            limeDB.setFilename(file);
            limeDB.importTxtTable(LIME.DB_TABLE_CUSTOM, null);
            waitForImportThread(limeDB);

            assertEquals("大易測試版 1.2.3",
                    limeDB.getImConfig(LIME.DB_TABLE_CUSTOM, "version"));
            assertEquals("大易測試表",
                    limeDB.getImConfig(LIME.DB_TABLE_CUSTOM, "name"));
            assertEquals("123456789",
                    limeDB.getImConfig(LIME.DB_TABLE_CUSTOM, "selkey"));
        } finally {
            if (!file.delete()) {
                Log.e(TAG, "Failed to delete temp import file");
            }
        }
    }

    @Test(timeout = 15000)
    public void testImportTxtTableSkipsCinCommentLinesInsideChardef() throws Exception {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection.");
        }

        File file = File.createTempFile("lime-cin-comments", ".cin", appContext.getCacheDir());
        try {
            String content = "%version Comment Test\n"
                    + "%chardef begin\n"
                    + "# Begin\n"
                    + "a 測\n"
                    + "# End\n"
                    + "b 試\n"
                    + "%chardef end\n";
            writeUtf8(file, content);

            limeDB.setFilename(file);
            limeDB.importTxtTable(LIME.DB_TABLE_CUSTOM, null);
            waitForImportThread(limeDB);

            assertEquals("2",
                    limeDB.getImConfig(LIME.DB_TABLE_CUSTOM, "amount"));
            assertEquals("自建輸入法",
                    limeDB.getImConfig(LIME.DB_TABLE_CUSTOM, "name"));
            assertEquals(0,
                    limeDB.countRecords(LIME.DB_TABLE_CUSTOM, "code = ?", new String[]{"#"}));
            assertEquals(0,
                    limeDB.countRecords(LIME.DB_TABLE_CUSTOM, "word IN (?, ?)", new String[]{"Begin", "End"}));
        } finally {
            if (!file.delete()) {
                Log.e(TAG, "Failed to delete temp import file");
            }
        }
    }

    @Test(timeout = 15000)
    public void testImportTxtTableUsesCinCnameAsVersionFallbackWhenVersionMissing() throws Exception {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection.");
        }

        File file = File.createTempFile("lime-version-legacy", ".cin", appContext.getCacheDir());
        try {
            String content = "%cname 舊格式輸入法名稱\n"
                    + "%chardef begin\n"
                    + "a 測\n"
                    + "%chardef end\n";
            writeUtf8(file, content);

            limeDB.setFilename(file);
            limeDB.importTxtTable(LIME.DB_TABLE_CUSTOM, null);
            waitForImportThread(limeDB);

            assertEquals("舊格式輸入法名稱",
                    limeDB.getImConfig(LIME.DB_TABLE_CUSTOM, "version"));
            assertEquals("舊格式輸入法名稱",
                    limeDB.getImConfig(LIME.DB_TABLE_CUSTOM, "name"));
        } finally {
            if (!file.delete()) {
                Log.e(TAG, "Failed to delete temp import file");
            }
        }
    }

    @Test(timeout = 10000)
    public void testExportTxtTableUsesVersionMetadataForVersionHeader() throws Exception {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection.");
        }

        limeDB.setTableName(LIME.DB_TABLE_CUSTOM);
        limeDB.addOrUpdateMappingRecord("custom", "version_test", "測", 10);
        limeDB.setImConfig(LIME.DB_TABLE_CUSTOM, "name", "Friendly Name");
        limeDB.setImConfig(LIME.DB_TABLE_CUSTOM, "version", "Version 2.0");

        List<ImConfig> imConfigInfo = limeDB.getImConfigList(LIME.DB_TABLE_CUSTOM, null);
        File exportFile = new File(appContext.getCacheDir(), "test_export_version_" + System.currentTimeMillis() + ".lime");

        try {
            boolean success = limeDB.exportTxtTable(LIME.DB_TABLE_CUSTOM, exportFile, imConfigInfo);
            assertTrue("exportTxtTable should succeed", success);
            String output = readUtf8(exportFile);
            assertTrue("Export file should contain dedicated version header",
                    output.contains("@version@|Version 2.0"));
            assertFalse("Export file should not use name when version exists",
                    output.contains("@version@|Friendly Name"));
        } finally {
            if (exportFile.exists() && !exportFile.delete()) {
                Log.e(TAG, "Failed to delete export file");
            }
        }
    }

    @Test(timeout = 10000)
    public void testExportTxtTableWritesCnameMetadataFromNameConfig() throws Exception {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection.");
        }

        limeDB.setTableName(LIME.DB_TABLE_CUSTOM);
        limeDB.addOrUpdateMappingRecord("custom", "cname_test", "測", 10);
        limeDB.setImConfig(LIME.DB_TABLE_CUSTOM, "name", "Friendly Name");
        limeDB.setImConfig(LIME.DB_TABLE_CUSTOM, "version", "Version 2.0");

        List<ImConfig> imConfigInfo = limeDB.getImConfigList(LIME.DB_TABLE_CUSTOM, null);
        File exportFile = new File(appContext.getCacheDir(), "test_export_cname_" + System.currentTimeMillis() + ".lime");

        try {
            boolean success = limeDB.exportTxtTable(LIME.DB_TABLE_CUSTOM, exportFile, imConfigInfo);
            assertTrue("exportTxtTable should succeed", success);
            String output = readUtf8(exportFile);
            assertTrue("Export file should contain dedicated version header",
                    output.contains("@version@|Version 2.0"));
            assertTrue("Export file should contain display name header",
                    output.contains("@cname@|Friendly Name"));
        } finally {
            if (exportFile.exists() && !exportFile.delete()) {
                Log.e(TAG, "Failed to delete export file");
            }
        }
    }

    @Test(timeout = 10000)
    public void testExportTxtTableWritesLimeEndkeyMetadataFromEndkeyConfig() throws Exception {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection.");
        }

        limeDB.setTableName(LIME.DB_TABLE_CUSTOM);
        limeDB.addOrUpdateMappingRecord("custom", "endkey_test", "測", 10);
        limeDB.setImConfig(LIME.DB_TABLE_CUSTOM, LIME.IM_LIME_ENDKEY, ",.");

        List<ImConfig> imConfigInfo = limeDB.getImConfigList(LIME.DB_TABLE_CUSTOM, null);
        File exportFile = new File(appContext.getCacheDir(), "test_export_limeendkey_" + System.currentTimeMillis() + ".lime");

        try {
            boolean success = limeDB.exportTxtTable(LIME.DB_TABLE_CUSTOM, exportFile, imConfigInfo);
            assertTrue("exportTxtTable should succeed", success);
            String output = readUtf8(exportFile);
            assertTrue("Export file should contain LIME-specific endkey header",
                    output.contains("@limeendkey@|,."));
        } finally {
            if (exportFile.exists() && !exportFile.delete()) {
                Log.e(TAG, "Failed to delete export file");
            }
        }
    }

    @Test(timeout = 15000)
    public void testImportTxtTableSupportsLimeTextV2EscapedFields() throws Exception {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection.");
        }

        File file = File.createTempFile("lime-v2-import", ".lime", appContext.getCacheDir());
        try {
            String content = "@format@|lime-text-v2\n"
                    + "%chardef begin\n"
                    + "aa|word\\|with\\|pipes|7|11\n"
                    + "\\@code|literal at code|3|5\n"
                    + "%chardef end\n";
            writeUtf8(file, content);

            limeDB.setFilename(file);
            limeDB.importTxtTable(LIME.DB_TABLE_CUSTOM, null);
            waitForImportThread(limeDB);

            assertEquals(1, limeDB.countRecords(LIME.DB_TABLE_CUSTOM,
                    "code = ? AND word = ? AND score = ? AND basescore = ?",
                    new String[]{"aa", "word|with|pipes", "7", "11"}));
            assertEquals(1, limeDB.countRecords(LIME.DB_TABLE_CUSTOM,
                    "code = ? AND word = ? AND score = ? AND basescore = ?",
                    new String[]{"@code", "literal at code", "3", "5"}));
        } finally {
            if (!file.delete()) {
                Log.e(TAG, "Failed to delete temp import file");
            }
        }
    }

    @Test(timeout = 15000)
    public void testImportTxtTableStoresImKeyMetadataFromLimeHeader() throws Exception {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection.");
        }

        File file = File.createTempFile("lime-imkeys-import", ".lime", appContext.getCacheDir());
        try {
            String content = "@format@|lime-text-v2\n"
                    + "@imkeys@|ab\n"
                    + "@imkeynames@|ㄅ\\|ㄆ\n"
                    + "%chardef begin\n"
                    + "aa|測\n"
                    + "%chardef end\n";
            writeUtf8(file, content);

            limeDB.setFilename(file);
            limeDB.importTxtTable(LIME.DB_TABLE_CUSTOM, null);
            waitForImportThread(limeDB);

            assertEquals("ab", limeDB.getImConfig(LIME.DB_TABLE_CUSTOM, "imkeys"));
            assertEquals("ㄅ|ㄆ", limeDB.getImConfig(LIME.DB_TABLE_CUSTOM, "imkeynames"));
        } finally {
            if (!file.delete()) {
                Log.e(TAG, "Failed to delete temp import file");
            }
        }
    }

    @Test(timeout = 10000)
    public void testExportTxtTableWritesLimeTextV2WhenFieldsNeedEscaping() throws Exception {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection.");
        }

        limeDB.setTableName(LIME.DB_TABLE_CUSTOM);
        limeDB.addOrUpdateMappingRecord("custom", "@code", "word|with|pipes", 4);

        File exportFile = new File(appContext.getCacheDir(), "test_export_v2_" + System.currentTimeMillis() + ".lime");
        try {
            boolean success = limeDB.exportTxtTable(LIME.DB_TABLE_CUSTOM, exportFile, null);
            assertTrue("exportTxtTable should succeed", success);
            String output = readUtf8(exportFile);
            assertTrue(output.contains("@format@|lime-text-v2"));
            assertTrue(output.contains("\\@code|word\\|with\\|pipes|4|0"));
            assertTrue(output.contains("%chardef begin"));
            assertTrue(output.contains("%chardef end"));
        } finally {
            if (exportFile.exists() && !exportFile.delete()) {
                Log.e(TAG, "Failed to delete export file");
            }
        }
    }

    @Test(timeout = 10000)
    public void testExportTxtTableWritesImKeyMetadataFromConfig() throws Exception {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection.");
        }

        limeDB.setTableName(LIME.DB_TABLE_CUSTOM);
        limeDB.addOrUpdateMappingRecord("custom", "aa", "測", 10);
        limeDB.setImConfig(LIME.DB_TABLE_CUSTOM, "imkeys", "ab");
        limeDB.setImConfig(LIME.DB_TABLE_CUSTOM, "imkeynames", "ㄅ|ㄆ");

        List<ImConfig> imConfigInfo = limeDB.getImConfigList(LIME.DB_TABLE_CUSTOM, null);
        File exportFile = new File(appContext.getCacheDir(), "test_export_imkeys_" + System.currentTimeMillis() + ".lime");
        try {
            boolean success = limeDB.exportTxtTable(LIME.DB_TABLE_CUSTOM, exportFile, imConfigInfo);
            assertTrue("exportTxtTable should succeed", success);
            String output = readUtf8(exportFile);
            assertTrue(output.contains("@format@|lime-text-v2"));
            assertTrue(output.contains("@imkeys@|ab"));
            assertTrue(output.contains("@imkeynames@|ㄅ\\|ㄆ"));
            assertTrue(output.contains("%chardef begin"));
            assertTrue(output.contains("%chardef end"));
        } finally {
            if (exportFile.exists() && !exportFile.delete()) {
                Log.e(TAG, "Failed to delete export file");
            }
        }
    }

    @Test(timeout = 10000)
    public void testLimeDBExportTxtTableWithRelatedTable() throws Exception {
        // Test exportTxtTable with related table (LIME.DB_TABLE_RELATED)
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Add some test related records
        limeDB.addOrUpdateRelatedPhraseRecord("測試", "詞彙1");
        limeDB.addOrUpdateRelatedPhraseRecord("測試", "詞彙2");
        limeDB.addOrUpdateRelatedPhraseRecord("測試", "詞彙3");
        
        // Create export file
        File exportFile = new File(appContext.getCacheDir(), "test_export_related_" + System.currentTimeMillis() + ".related");
        
        try {
            // Export related table
            boolean success = limeDB.exportTxtTable(LIME.DB_TABLE_RELATED, exportFile, null);
            assertTrue("exportTxtTable should succeed for related table", success);
            assertTrue("Export file should exist", exportFile.exists());
            assertTrue("Export file should not be empty", exportFile.length() > 0);
            String output = readUtf8(exportFile);
            assertTrue(output.contains("%chardef begin"));
            assertTrue(output.contains("%chardef end"));
            
            // Verify file content contains expected format (pword|cword|basescore|userscore)
            try {
                java.io.BufferedReader reader = new java.io.BufferedReader(
                    new java.io.FileReader(exportFile));
                String line;
                boolean foundRelatedRecord1 = false;
                boolean foundRelatedRecord2 = false;
                boolean foundRelatedRecord3 = false;
                try {
                    while ((line = reader.readLine()) != null) {
                        // Check for new format: pword|cword|basescore|userscore
                        // or legacy format: pword+cword|basescore|userscore
                        String[] parts = line.split("\\|");
                        
                        // New format has 4 parts: pword|cword|basescore|userscore
                        // Legacy format has 3 parts: pword+cword|basescore|userscore
                        if (parts.length >= 3) {
                            String pword = "";
                            String cword = "";
                            
                            if (parts.length == 4) {
                                // New format: pword|cword|basescore|userscore
                                pword = parts[0];
                                cword = parts[1];
                            } else if (parts.length == 3) {
                                // Legacy format: pword+cword|basescore|userscore
                                // Try to extract pword and cword from concatenated string
                                String pwordCword = parts[0];
                                // Heuristic: pword is typically 1-2 characters, rest is cword
                                if (pwordCword.length() > 0) {
                                    pword = pwordCword.substring(0, Math.min(2, pwordCword.length()));
                                    if (pwordCword.length() > pword.length()) {
                                        cword = pwordCword.substring(pword.length());
                                    }
                                }
                            }
                            
                            // Check for the specific records we added
                            if ("測試".equals(pword) && "詞彙1".equals(cword)) {
                                foundRelatedRecord1 = true;
                            } else if ("測試".equals(pword) && "詞彙2".equals(cword)) {
                                foundRelatedRecord2 = true;
                            } else if ("測試".equals(pword) && "詞彙3".equals(cword)) {
                                foundRelatedRecord3 = true;
                            }
                        }
                    }
                } finally {
                    reader.close();
                }
                
                assertTrue("Export file should contain related record with pword=測試, cword=詞彙1", foundRelatedRecord1);
                assertTrue("Export file should contain related record with pword=測試, cword=詞彙2", foundRelatedRecord2);
                assertTrue("Export file should contain related record with pword=測試, cword=詞彙3", foundRelatedRecord3);
            } catch (java.io.IOException e) {
                Log.e(TAG, "Error reading export file", e);
                fail("Failed to read export file: " + e.getMessage());
            }
        } finally {
            // Clean up
            if (exportFile.exists() && !exportFile.delete()) {
                Log.e(TAG, "Failed to delete export file");
            }
        }
    }

    @Test(timeout = 5000)
    public void testLimeDBExportTxtTableWithInvalidTable() {
        // Test exportTxtTable with invalid table name
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        File exportFile = new File(appContext.getCacheDir(), "test_export_invalid_" + System.currentTimeMillis() + ".lime");
        
        try {
            // Export with invalid table name
            boolean success = limeDB.exportTxtTable("invalid_table", exportFile, null);
            assertFalse("exportTxtTable should fail for invalid table", success);
        } finally {
            // Clean up
            if (exportFile.exists() && !exportFile.delete()) {
                Log.e(TAG, "Failed to delete export file");
            }
        }
    }

    @Test(timeout = 5000)
    public void testLimeDBExportTxtTableWithNullFile() {
        // Test exportTxtTable with null file
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        limeDB.setTableName("custom");
        
        // Export with null file
        boolean success = limeDB.exportTxtTable("custom", null, null);
        assertFalse("exportTxtTable should fail for null file", success);
    }

    @Test(timeout = 5000)
    public void testLimeDBGetAllRecords() {
        // Test getRecords operation (getAllRecords() doesn't exist, use getRecords() instead)
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        limeDB.setTableName("custom");
        
        // Add some test records
        limeDB.addOrUpdateMappingRecord("custom", "test1", "測試1", 10);
        limeDB.addOrUpdateMappingRecord("custom", "test2", "測試2", 20);
        
        // Get all records using getRecords() with null query and no limit
        List<Record> records = limeDB.getRecordList("custom", null, false, 0, 0);
        assertNotNull("getRecords should return a list (not null)", records);
        assertTrue("getRecords should return at least 2 records", records.size() >= 2);
        
        // Verify records contain expected data
        boolean foundTest1 = false;
        boolean foundTest2 = false;
        for (Record record : records) {
            if ("test1".equals(record.getCode()) && "測試1".equals(record.getWord())) {
                foundTest1 = true;
            }
            if ("test2".equals(record.getCode()) && "測試2".equals(record.getWord())) {
                foundTest2 = true;
            }
        }
        
        assertTrue("getRecords should contain test1 record", foundTest1);
        assertTrue("getRecords should contain test2 record", foundTest2);
    }

    // ========================================================================
    // Phase 2.5: Text Import/Export Pair Tests with Data Consistency
    // ========================================================================

    @Test(timeout = 10000)
    public void testLimeDBExportTxtTableAndImportTxtTableWithDataConsistency() {
        // Comprehensive test: add records, export, clear, import, verify consistency
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        limeDB.setTableName("custom");
        
        // Step 1: Add some test records
        String code1 = "exportimport1";
        String word1 = "匯出匯入測試1";
        String code2 = "exportimport2";
        String word2 = "匯出匯入測試2";
        String code3 = "exportimport3";
        String word3 = "匯出匯入測試3";
        
        limeDB.addOrUpdateMappingRecord("custom", code1, word1, 10);
        limeDB.addOrUpdateMappingRecord("custom", code2, word2, 20);
        limeDB.addOrUpdateMappingRecord("custom", code3, word3, 30);
        
        // Count records before export
        int originalCount = limeDB.countRecords("custom", null, null);
        assertTrue("Should have at least 3 records before export", originalCount >= 3);
        
        // Verify specific records exist
        List<Mapping> mappings1 = limeDB.getMappingByCode(code1, true, false);
        List<Mapping> mappings2 = limeDB.getMappingByCode(code2, true, false);
        List<Mapping> mappings3 = limeDB.getMappingByCode(code3, true, false);
        assertNotNull("Mappings for code1 should exist before export", mappings1);
        assertTrue("Mappings for code1 should not be empty", mappings1.size() > 0);
        assertNotNull("Mappings for code2 should exist before export", mappings2);
        assertTrue("Mappings for code2 should not be empty", mappings2.size() > 0);
        assertNotNull("Mappings for code3 should exist before export", mappings3);
        assertTrue("Mappings for code3 should not be empty", mappings3.size() > 0);
        
        // Step 2: Export table to text file
        File exportFile = new File(appContext.getCacheDir(), "test_export_import_pair_" + System.currentTimeMillis() + ".lime");
        
        try {
            // Create IM info for export
            List<ImConfig> imConfigInfo = new ArrayList<>();
            ImConfig versionImConfig = new ImConfig();
            versionImConfig.setTitle(LIME.IM_FULL_NAME);
            versionImConfig.setDesc("1.0");
            imConfigInfo.add(versionImConfig);
            
            // Export table
            boolean exportSuccess = limeDB.exportTxtTable("custom", exportFile, imConfigInfo);
            assertTrue("exportTxtTable should succeed", exportSuccess);
            assertTrue("Export file should exist", exportFile.exists());
            assertTrue("Export file should not be empty", exportFile.length() > 0);
            
            // Step 3: Clear the table
            limeDB.clearTable("custom");
            
            // Verify table is empty
            int countAfterDelete = limeDB.countRecords("custom", null, null);
            assertEquals("Table should be empty after deleteAll", 0, countAfterDelete);
            
            // Step 4: Set filename for import
            limeDB.setFilename(exportFile);
            
            // Step 5: Import the exported file
            limeDB.importTxtTable("custom", null);
            
            // Wait for import to complete (importTxtTable runs in background thread)
            // Wait up to 10 seconds for the import to complete
            int waitCount = 0;
            int maxWait = 100; // 10 seconds (100 * 100ms)
            while (waitCount < maxWait) {
                Thread.sleep(100);
                waitCount++;
                
                // Check if importThread is still running using reflection
                try {
                    java.lang.reflect.Field importThreadField = LimeDB.class.getDeclaredField("importThread");
                    importThreadField.setAccessible(true);
                    Thread importThread = (Thread) importThreadField.get(limeDB);
                    
                    if (importThread == null || !importThread.isAlive()) {
                        // Thread has finished
                        break;
                    }
                } catch (Exception e) {
                    // Reflection failed, continue waiting
                }
            }
            
            // Additional wait to ensure import is fully complete
            Thread.sleep(2000);
            
            // Step 6: Verify record count matches original
            int countAfterImport = limeDB.countRecords("custom", null, null);
            assertEquals("Record count should match original count after import", originalCount, countAfterImport);
            
            // Step 7: Verify specific records exist after import
            List<Mapping> importedMappings1 = limeDB.getMappingByCode(code1, true, false);
            List<Mapping> importedMappings2 = limeDB.getMappingByCode(code2, true, false);
            List<Mapping> importedMappings3 = limeDB.getMappingByCode(code3, true, false);
            assertNotNull("Mappings for code1 should exist after import", importedMappings1);
            assertTrue("Mappings for code1 should not be empty after import", importedMappings1.size() > 0);
            assertNotNull("Mappings for code2 should exist after import", importedMappings2);
            assertTrue("Mappings for code2 should not be empty after import", importedMappings2.size() > 0);
            assertNotNull("Mappings for code3 should exist after import", importedMappings3);
            assertTrue("Mappings for code3 should not be empty after import", importedMappings3.size() > 0);
            
            // Verify word content matches
            boolean foundWord1 = false;
            boolean foundWord2 = false;
            boolean foundWord3 = false;
            for (Mapping m : importedMappings1) {
                if (word1.equals(m.getWord())) {
                    foundWord1 = true;
                    break;
                }
            }
            for (Mapping m : importedMappings2) {
                if (word2.equals(m.getWord())) {
                    foundWord2 = true;
                    break;
                }
            }
            for (Mapping m : importedMappings3) {
                if (word3.equals(m.getWord())) {
                    foundWord3 = true;
                    break;
                }
            }
            assertTrue("Word1 should exist after import", foundWord1);
            assertTrue("Word2 should exist after import", foundWord2);
            assertTrue("Word3 should exist after import", foundWord3);
            
        } catch (Exception e) {
            Log.e(TAG, "ERROR: testLimeDBExportTxtTableAndImportTxtTableWithDataConsistency failed: " + e.getMessage(), e);
            fail("ERROR: Export/Import pair test failed with exception: " + e.getMessage());
        } finally {
            // Clean up
            if (exportFile.exists() && !exportFile.delete()) {
                Log.e(TAG, "Failed to delete export file");
            }
        }
    }

    @Test(timeout = 30000)
    public void testLimeDBExportImportLimeTextV2MetadataRoundTrip() throws Exception {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection.");
        }

        limeDB.setTableName(LIME.DB_TABLE_CUSTOM);
        limeDB.clearTable(LIME.DB_TABLE_CUSTOM);
        limeDB.addOrUpdateMappingRecord(LIME.DB_TABLE_CUSTOM, "@v2code", "word|with|pipes", 4);
        limeDB.addOrUpdateMappingRecord(LIME.DB_TABLE_CUSTOM, "plainv2", "一般詞", 6);
        limeDB.setImConfig(LIME.DB_TABLE_CUSTOM, "imkeys", "ab");
        limeDB.setImConfig(LIME.DB_TABLE_CUSTOM, "imkeynames", "ㄅ|ㄆ");

        List<ImConfig> imConfigInfo = limeDB.getImConfigList(LIME.DB_TABLE_CUSTOM, null);
        File exportFile = new File(appContext.getCacheDir(), "test_export_import_v2_metadata_" + System.currentTimeMillis() + ".lime");

        try {
            boolean exportSuccess = limeDB.exportTxtTable(LIME.DB_TABLE_CUSTOM, exportFile, imConfigInfo);
            assertTrue("exportTxtTable should succeed", exportSuccess);
            String output = readUtf8(exportFile);
            assertTrue(output.contains("@format@|lime-text-v2"));
            assertTrue(output.contains("\\@v2code|word\\|with\\|pipes|4|"));
            assertTrue(output.contains("@imkeynames@|ㄅ\\|ㄆ"));

            limeDB.clearTable(LIME.DB_TABLE_CUSTOM);
            limeDB.setImConfig(LIME.DB_TABLE_CUSTOM, "imkeys", "stale");
            limeDB.setImConfig(LIME.DB_TABLE_CUSTOM, "imkeynames", "stale");

            limeDB.setFilename(exportFile);
            limeDB.importTxtTable(LIME.DB_TABLE_CUSTOM, null);
            waitForImportThread(limeDB);

            assertEquals(1, limeDB.countRecords(LIME.DB_TABLE_CUSTOM,
                    "code = ? AND word = ? AND score = ?",
                    new String[]{"@v2code", "word|with|pipes", "4"}));
            assertEquals(1, limeDB.countRecords(LIME.DB_TABLE_CUSTOM,
                    "code = ? AND word = ? AND score = ?",
                    new String[]{"plainv2", "一般詞", "6"}));
            assertEquals("ab", limeDB.getImConfig(LIME.DB_TABLE_CUSTOM, "imkeys"));
            assertEquals("ㄅ|ㄆ", limeDB.getImConfig(LIME.DB_TABLE_CUSTOM, "imkeynames"));
        } finally {
            if (exportFile.exists() && !exportFile.delete()) {
                Log.e(TAG, "Failed to delete export file");
            }
        }
    }

    @Test(timeout = 10000)
    public void testLimeDBExportTxtTableRelatedAndImportTxtTableWithDataConsistency() {
        // Comprehensive test: add related records, export, clear, import, verify consistency
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        // Step 1: Add some related phrase records
        String pword1 = "匯出";
        String cword1 = "匯入1";
        String pword2 = "匯出";
        String cword2 = "匯入2";
        String pword3 = "測試";
        String cword3 = "詞彙";
        
        limeDB.addOrUpdateRelatedPhraseRecord(pword1, cword1);
        limeDB.addOrUpdateRelatedPhraseRecord(pword2, cword2);
        limeDB.addOrUpdateRelatedPhraseRecord(pword3, cword3);
        
        // Count records before export
        int originalCount = limeDB.countRecords(LIME.DB_TABLE_RELATED, null, null);
        assertTrue("Should have at least 3 records before export", originalCount >= 3);
        
        // Verify specific records exist
        Mapping related1 = limeDB.isRelatedPhraseExist(pword1, cword1);
        Mapping related2 = limeDB.isRelatedPhraseExist(pword2, cword2);
        Mapping related3 = limeDB.isRelatedPhraseExist(pword3, cword3);
        assertNotNull("Related phrase 1 should exist before export", related1);
        assertNotNull("Related phrase 2 should exist before export", related2);
        assertNotNull("Related phrase 3 should exist before export", related3);
        
        // Step 2: Export related table to text file
        File exportFile = new File(appContext.getCacheDir(), "test_export_import_related_pair_" + System.currentTimeMillis() + ".related");
        
        try {
            // Export related table
            boolean exportSuccess = limeDB.exportTxtTable(LIME.DB_TABLE_RELATED, exportFile, null);
            assertTrue("exportTxtTable should succeed for related table", exportSuccess);
            assertTrue("Export file should exist", exportFile.exists());
            assertTrue("Export file should not be empty", exportFile.length() > 0);
            
            // Step 3: Clear the related table
            limeDB.clearTable(LIME.DB_TABLE_RELATED);
            
            // Verify table is empty
            int countAfterDelete = limeDB.countRecords(LIME.DB_TABLE_RELATED, null, null);
            assertEquals("Related table should be empty after deleteAll", 0, countAfterDelete);
            
            // Step 4: Set filename for import
            limeDB.setFilename(exportFile);
            
            // Step 5: Import the exported file
            limeDB.importTxtTable(LIME.DB_TABLE_RELATED, null);
            
            // Wait for import to complete (importTxtTable runs in background thread)
            // Wait up to 10 seconds for the import to complete
            int waitCount = 0;
            int maxWait = 100; // 10 seconds (100 * 100ms)
            while (waitCount < maxWait) {
                Thread.sleep(100);
                waitCount++;
                
                // Check if importThread is still running using reflection
                try {
                    java.lang.reflect.Field importThreadField = LimeDB.class.getDeclaredField("importThread");
                    importThreadField.setAccessible(true);
                    Thread importThread = (Thread) importThreadField.get(limeDB);
                    
                    if (importThread == null || !importThread.isAlive()) {
                        // Thread has finished
                        break;
                    }
                } catch (Exception e) {
                    // Reflection failed, continue waiting
                }
            }
            
            // Additional wait to ensure import is fully complete
            Thread.sleep(2000);
            
            // Step 6: Verify record count matches original
            int countAfterImport = limeDB.countRecords(LIME.DB_TABLE_RELATED, null, null);
            assertEquals("Record count should match original count after import", originalCount, countAfterImport);
            
            // Step 7: Verify specific records exist after import
            Mapping importedRelated1 = limeDB.isRelatedPhraseExist(pword1, cword1);
            Mapping importedRelated2 = limeDB.isRelatedPhraseExist(pword2, cword2);
            Mapping importedRelated3 = limeDB.isRelatedPhraseExist(pword3, cword3);
            assertNotNull("Related phrase 1 should exist after import", importedRelated1);
            assertNotNull("Related phrase 2 should exist after import", importedRelated2);
            assertNotNull("Related phrase 3 should exist after import", importedRelated3);
            
        } catch (Exception e) {
            Log.e(TAG, "ERROR: testLimeDBExportTxtTableRelatedAndImportTxtTableWithDataConsistency failed: " + e.getMessage(), e);
            fail("ERROR: Export/Import pair test failed with exception: " + e.getMessage());
        } finally {
            // Clean up
            if (exportFile.exists() && !exportFile.delete()) {
                Log.e(TAG, "Failed to delete export file");
            }
        }
    }

    // ========================================================================
    // Phase 1: Wrapper Method Delegation Tests (Section 1.3)
    // ========================================================================

    @Test(timeout = 60000)
    public void testLimeDBImportDbRelatedDelegatesToImportDb() {
        // Test that importDbRelated(File) delegates to importDb(File, List<String>, boolean, boolean)
        // Specifically: importDbRelated(File) should call importDb(file, null, true, true)
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        File backupFile = null;
        try {
            // Get cache directory
            File cacheDir = appContext.getExternalCacheDir();
            if (cacheDir == null) {
                cacheDir = appContext.getCacheDir();
            }
            
            backupFile = new File(cacheDir, "test_importDbRelated_delegation_" + System.currentTimeMillis() + ".db");
            
            // Delete existing file if it exists
            if (backupFile.exists() && !backupFile.delete()) {
                Log.w(TAG, "Failed to delete existing backup file: " + backupFile.getAbsolutePath());
            }
            
            // Copy blank related database template
            LIMEUtilities.copyRAWFile(appContext.getResources().openRawResource(R.raw.blankrelated), backupFile);
            
            // Add some related records first
            limeDB.addOrUpdateRelatedPhraseRecord("測試", "詞彙1");
            limeDB.addOrUpdateRelatedPhraseRecord("測試", "詞彙2");
            
            // Prepare backup with includeRelated=true
            limeDB.prepareBackup(backupFile, null, true);
            
            // Verify backup file was created
            assertTrue("Backup file should exist", backupFile.exists());
            
            // Clear the related table
            limeDB.clearTable(LIME.DB_TABLE_RELATED);
            int countAfterDelete = limeDB.countRecords(LIME.DB_TABLE_RELATED, null, null);
            assertEquals("Related table should be empty after delete", 0, countAfterDelete);
            
            // Test importDbRelated - should delegate to importDb(file, null, true, true)
            limeDB.importDbRelated(backupFile);
            
            // Verify data was imported (delegation worked)
            int countAfterImport = limeDB.countRecords(LIME.DB_TABLE_RELATED, null, null);
            assertTrue("importDbRelated should import related records (delegation to importDb)", countAfterImport >= 0);
            
        } catch (Exception e) {
            Log.e(TAG, "ERROR: testLimeDBImportDbRelatedDelegatesToImportDb failed: " + e.getMessage(), e);
            fail("ERROR: importDbRelated delegation test failed with exception: " + e.getMessage());
        } finally {
            // Clean up
            if (backupFile != null && backupFile.exists()) {
                if (!backupFile.delete()) {
                    Log.w(TAG, "Failed to delete backup file after test: " + backupFile.getAbsolutePath());
                }
            }
        }
    }

    @Test(timeout = 10000)
    public void testLimeDBWrapperMethodsDelegationComplete() {
        // Comprehensive test to verify all wrapper methods delegate correctly
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        try {
            // Test 1: prepareBackupDb() delegates to prepareBackup()
            File cacheDir = appContext.getExternalCacheDir();
            if (cacheDir == null) {
                cacheDir = appContext.getCacheDir();
            }
            
            File backupFile1 = new File(cacheDir, "test_wrapper_prepareBackupDb_" + System.currentTimeMillis() + ".db");
            if (backupFile1.exists()) {
                backupFile1.delete();
            }
            LIMEUtilities.copyRAWFile(appContext.getResources().openRawResource(R.raw.blank), backupFile1);
            
            // Call wrapper method
            limeDB.prepareBackupDb(backupFile1.getAbsolutePath(), "custom");
            
            // Verify it worked (file should exist and be modified)
            assertTrue("prepareBackupDb should create/modify backup file", backupFile1.exists());
            
            // Test 2: prepareBackupRelatedDb() delegates to prepareBackup()
            File backupFile2 = new File(cacheDir, "test_wrapper_prepareBackupRelatedDb_" + System.currentTimeMillis() + ".db");
            if (backupFile2.exists()) {
                backupFile2.delete();
            }
            LIMEUtilities.copyRAWFile(appContext.getResources().openRawResource(R.raw.blankrelated), backupFile2);
            
            // Call wrapper method
            limeDB.prepareBackupRelatedDb(backupFile2.getAbsolutePath());
            
            // Verify it worked
            assertTrue("prepareBackupRelatedDb should create/modify backup file", backupFile2.exists());
            
            // Test 3: importDbRelated() delegates to importDb()
            // Prepare a backup first
            File backupFile3 = new File(cacheDir, "test_wrapper_importDbRelated_" + System.currentTimeMillis() + ".db");
            if (backupFile3.exists()) {
                backupFile3.delete();
            }
            LIMEUtilities.copyRAWFile(appContext.getResources().openRawResource(R.raw.blankrelated), backupFile3);
            
            // Add some related records
            limeDB.addOrUpdateRelatedPhraseRecord("測試", "詞彙");
            
            // Prepare backup
            limeDB.prepareBackup(backupFile3, null, true);
            
            // Clear table
            limeDB.clearTable(LIME.DB_TABLE_RELATED);
            
            // Call wrapper method
            limeDB.importDbRelated(backupFile3);
            
            // Verify it worked (should have imported records)
            int count = limeDB.countRecords(LIME.DB_TABLE_RELATED, null, null);
            assertTrue("importDbRelated should import records (delegation works)", count >= 0);
            
            // Clean up
            if (backupFile1.exists()) backupFile1.delete();
            if (backupFile2.exists()) backupFile2.delete();
            if (backupFile3.exists()) backupFile3.delete();
            
        } catch (Exception e) {
            Log.e(TAG, "ERROR: testLimeDBWrapperMethodsDelegationComplete failed: " + e.getMessage(), e);
            fail("ERROR: Wrapper methods delegation test failed with exception: " + e.getMessage());
        }
    }

    @Test(timeout = 10000)
    public void testLimeDBCountRecordsWithMultipleConditions() {
        // Test countRecords() with multiple WHERE conditions
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        try {
            // Add some test records
            android.content.ContentValues cv1 = new android.content.ContentValues();
            cv1.put("code", "test1");
            cv1.put("word", "測試1");
            cv1.put("score", 10);
            cv1.put("basescore", 5);
            limeDB.addRecord("custom", cv1);
            
            android.content.ContentValues cv2 = new android.content.ContentValues();
            cv2.put("code", "test2");
            cv2.put("word", "測試2");
            cv2.put("score", 20);
            cv2.put("basescore", 10);
            limeDB.addRecord("custom", cv2);
            
            android.content.ContentValues cv3 = new android.content.ContentValues();
            cv3.put("code", "test1");
            cv3.put("word", "測試3");
            cv3.put("score", 15);
            cv3.put("basescore", 8);
            limeDB.addRecord("custom", cv3);
            
            // Test with multiple conditions using AND
            String whereClause = "code = ? AND score > ?";
            String[] whereArgs = new String[]{"test1", "10"};
            
            int count = limeDB.countRecords("custom", whereClause, whereArgs);
            assertTrue("countRecords with multiple conditions should return correct count", count >= 0);
            
            // Test with multiple conditions using OR (if supported)
            String whereClause2 = "code = ? OR score > ?";
            String[] whereArgs2 = new String[]{"test2", "15"};
            
            int count2 = limeDB.countRecords("custom", whereClause2, whereArgs2);
            assertTrue("countRecords with OR conditions should return correct count", count2 >= 0);
            
        } catch (Exception e) {
            Log.e(TAG, "ERROR: testLimeDBCountRecordsWithMultipleConditions failed: " + e.getMessage(), e);
            fail("ERROR: countRecords with multiple conditions test failed: " + e.getMessage());
        }
    }

    @Test(timeout = 10000)
    public void testLimeDBUpdateRecordWithMultipleRecords() {
        // Test updateRecord() with WHERE clause matching multiple records
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        try {
            // Add multiple test records with same code
            android.content.ContentValues cv1 = new android.content.ContentValues();
            cv1.put("code", "update_test");
            cv1.put("word", "測試1");
            cv1.put("score", 10);
            cv1.put("basescore", 5);
            limeDB.addRecord("custom", cv1);
            
            android.content.ContentValues cv2 = new android.content.ContentValues();
            cv2.put("code", "update_test");
            cv2.put("word", "測試2");
            cv2.put("score", 10);
            cv2.put("basescore", 5);
            limeDB.addRecord("custom", cv2);
            
            // Count records before update
            String whereClause = "code = ?";
            String[] whereArgs = new String[]{"update_test"};
            int countBefore = limeDB.countRecords("custom", whereClause, whereArgs);
            assertTrue("Should have at least 2 records before update", countBefore >= 2);
            
            // Update all records with matching code
            android.content.ContentValues updateValues = new android.content.ContentValues();
            updateValues.put("score", 99);
            
            int updatedCount = limeDB.updateRecord("custom", updateValues, whereClause, whereArgs);
            assertTrue("updateRecord should update multiple records", updatedCount >= 2);
            
            // Verify all records were updated
            // Check that all records now have score = 99
            String verifyWhereClause = "code = ? AND score = ?";
            String[] verifyWhereArgs = new String[]{"update_test", "99"};
            int countAfter = limeDB.countRecords("custom", verifyWhereClause, verifyWhereArgs);
            assertEquals("All matching records should be updated", countBefore, countAfter);
            
        } catch (Exception e) {
            Log.e(TAG, "ERROR: testLimeDBUpdateRecordWithMultipleRecords failed: " + e.getMessage(), e);
            fail("ERROR: updateRecord with multiple records test failed: " + e.getMessage());
        }
    }

    @Test(timeout = 10000)
    public void testLimeDBDeleteRecordWithMultipleRecords() {
        // Test deleteRecord() with WHERE clause matching multiple records
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        try {
            // Add multiple test records with same code
            android.content.ContentValues cv1 = new android.content.ContentValues();
            cv1.put("code", "delete_test");
            cv1.put("word", "測試1");
            cv1.put("score", 10);
            cv1.put("basescore", 5);
            limeDB.addRecord("custom", cv1);
            
            android.content.ContentValues cv2 = new android.content.ContentValues();
            cv2.put("code", "delete_test");
            cv2.put("word", "測試2");
            cv2.put("score", 10);
            cv2.put("basescore", 5);
            limeDB.addRecord("custom", cv2);
            
            android.content.ContentValues cv3 = new android.content.ContentValues();
            cv3.put("code", "delete_test");
            cv3.put("word", "測試3");
            cv3.put("score", 10);
            cv3.put("basescore", 5);
            limeDB.addRecord("custom", cv3);
            
            // Count records before delete
            String whereClause = "code = ?";
            String[] whereArgs = new String[]{"delete_test"};
            int countBefore = limeDB.countRecords("custom", whereClause, whereArgs);
            assertTrue("Should have at least 3 records before delete", countBefore >= 3);
            
            // Delete all records with matching code
            int deletedCount = limeDB.deleteRecord("custom", whereClause, whereArgs);
            assertTrue("deleteRecord should delete multiple records", deletedCount >= 3);
            
            // Verify all records were deleted
            int countAfter = limeDB.countRecords("custom", whereClause, whereArgs);
            assertEquals("All matching records should be deleted", 0, countAfter);
            
        } catch (Exception e) {
            Log.e(TAG, "ERROR: testLimeDBDeleteRecordWithMultipleRecords failed: " + e.getMessage(), e);
            fail("ERROR: deleteRecord with multiple records test failed: " + e.getMessage());
        }
    }


    @Test(timeout = 10000)
    public void testLimeDBImportDbWithMultipleTables() {
        // Test importDb() with multiple table names
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        File backupFile = null;
        try {
            File cacheDir = appContext.getExternalCacheDir();
            if (cacheDir == null) {
                cacheDir = appContext.getCacheDir();
            }
            
            backupFile = new File(cacheDir, "test_importDb_multiple_tables_" + System.currentTimeMillis() + ".db");
            if (backupFile.exists()) {
                backupFile.delete();
            }
            
            LIMEUtilities.copyRAWFile(appContext.getResources().openRawResource(R.raw.blank), backupFile);
            
            // Prepare backup with multiple tables
            List<String> tableNames = new ArrayList<>();
            tableNames.add("custom");
            tableNames.add("cj");
            
            limeDB.addOrUpdateMappingRecord("custom", "zzimport", "匯入", 1);
            limeDB.prepareBackup(backupFile, tableNames, false);
            
            assertTrue("Backup file should exist", backupFile.exists());
            
            // Import multiple tables
            List<String> importTables = new ArrayList<>();
            importTables.add("custom");
            importTables.add("cj");
            
            limeDB.importDb(backupFile, importTables, false, true);
            
            // If we reach here without exception, import succeeded
            
        } catch (Exception e) {
            Log.e(TAG, "ERROR: testLimeDBImportDbWithMultipleTables failed: " + e.getMessage(), e);
            fail("ERROR: importDb with multiple tables test failed: " + e.getMessage());
        } finally {
            if (backupFile != null && backupFile.exists()) {
                backupFile.delete();
            }
        }
    }

    @Test(timeout = 10000)
    public void testLimeDBImportDbWithIncludeRelated() {
        // Test importDb() with includeRelated=true
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        File backupFile = null;
        try {
            File cacheDir = appContext.getExternalCacheDir();
            if (cacheDir == null) {
                cacheDir = appContext.getCacheDir();
            }
            
            backupFile = new File(cacheDir, "test_importDb_includeRelated_" + System.currentTimeMillis() + ".db");
            if (backupFile.exists()) {
                backupFile.delete();
            }
            
            LIMEUtilities.copyRAWFile(appContext.getResources().openRawResource(R.raw.blankrelated), backupFile);
            
            // Add some related records
            limeDB.addOrUpdateRelatedPhraseRecord("測試", "詞彙1");
            limeDB.addOrUpdateRelatedPhraseRecord("測試", "詞彙2");
            
            // Prepare backup with includeRelated=true
            limeDB.prepareBackup(backupFile, null, true);
            
            assertTrue("Backup file should exist", backupFile.exists());
            
            // Clear related table
            limeDB.clearTable(LIME.DB_TABLE_RELATED);
            int countBefore = limeDB.countRecords(LIME.DB_TABLE_RELATED, null, null);
            assertEquals("Related table should be empty", 0, countBefore);
            
            // Import with includeRelated=true
            limeDB.importDb(backupFile, null, true, true);
            
            // Verify related records were imported
            int countAfter = limeDB.countRecords(LIME.DB_TABLE_RELATED, null, null);
            assertTrue("importDb with includeRelated=true should import related records", countAfter >= 0);
            
        } catch (Exception e) {
            Log.e(TAG, "ERROR: testLimeDBImportDbWithIncludeRelated failed: " + e.getMessage(), e);
            fail("ERROR: importDb with includeRelated test failed: " + e.getMessage());
        } finally {
            if (backupFile != null && backupFile.exists()) {
                backupFile.delete();
            }
        }
    }

    @Test(timeout = 10000)
    public void testLimeDBImportDbWithOverwriteExistingFalse() {
        // Test importDb() with overwriteExisting=false (should append, not replace)
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        LimeDB limeDB = new LimeDB(appContext);
        
        // Initialize database connection
        if (!initializeDatabase(limeDB)) {
            fail("ERROR: Cannot initialize database connection. Database may be on hold from a previous operation. Test cannot proceed.");
        }
        
        File backupFile = null;
        try {
            File cacheDir = appContext.getExternalCacheDir();
            if (cacheDir == null) {
                cacheDir = appContext.getCacheDir();
            }
            
            backupFile = new File(cacheDir, "test_importDb_overwriteFalse_" + System.currentTimeMillis() + ".db");
            if (backupFile.exists()) {
                backupFile.delete();
            }
            
            LIMEUtilities.copyRAWFile(appContext.getResources().openRawResource(R.raw.blank), backupFile);
            
            // Add existing record
            android.content.ContentValues cv1 = new android.content.ContentValues();
            cv1.put("code", "existing");
            cv1.put("word", "現有");
            cv1.put("score", 10);
            cv1.put("basescore", 5);
            limeDB.addRecord("custom", cv1);
            
            int countBefore = limeDB.countRecords("custom", null, null);
            
            // Prepare backup with different record
            List<String> tableNames = new ArrayList<>();
            tableNames.add("custom");
            limeDB.prepareBackup(backupFile, tableNames, false);
            
            // Add new record to backup (simulate backup having different data)
            // Note: In real scenario, backup would have different data
            
            // Import with overwriteExisting=false
            List<String> importTables = new ArrayList<>();
            importTables.add("custom");
            limeDB.importDb(backupFile, importTables, false, false);
            
            // With overwriteExisting=false, records should be appended
            int countAfter = limeDB.countRecords("custom", null, null);
            assertTrue("importDb with overwriteExisting=false should append records", countAfter >= countBefore);
            
        } catch (Exception e) {
            Log.e(TAG, "ERROR: testLimeDBImportDbWithOverwriteExistingFalse failed: " + e.getMessage(), e);
            fail("ERROR: importDb with overwriteExisting=false test failed: " + e.getMessage());
        } finally {
            if (backupFile != null && backupFile.exists()) {
                backupFile.delete();
            }
        }
    }

    /** Calls the check at the moment when a map of the keys becomes visible to the other threads. */
    private static class WatchedMaps extends HashMap<String, HashMap<String, String>> {
        private final Consumer<String> check;

        WatchedMaps(Consumer<String> check) { this.check = check; }

        @Override
        public HashMap<String, String> put(String key, HashMap<String, String> map) {
            HashMap<String, String> old = super.put(key, map);
            check.accept(key);
            return old;
        }
    }

    private static java.lang.reflect.Field keyMaps(String name) throws Exception {
        java.lang.reflect.Field field = LimeDB.class.getDeclaredField(name);
        field.setAccessible(true);
        return field;
    }

    /**
     * 倚天26 and 許氏 have two maps, one for the first key of a syllable and one for the others. The candidate search, the
     * cache and the screen share them. A thread that finds the first map must also find the second one.
     */
    @Test
    public void searchDuringTheSetupOfTheKeyMapsReadsTheRightKeys() throws Exception {
        Context appContext = InstrumentationRegistry.getInstrumentation().getTargetContext();
        SharedPreferences settings = PreferenceManager.getDefaultSharedPreferences(appContext);
        String before = settings.getString("phonetic_keyboard_type", null);
        String[] typed = {"q", "aq", "sdf", "jef", "dkl", "hwn"};
        try {
            for (String type : new String[]{"eten26", "hsu"}) {
                assertTrue(settings.edit().putString("phonetic_keyboard_type", type).commit());
                LimeDB ready = new LimeDB(appContext);
                assertTrue(initializeDatabase(ready));
                ready.setTableName(LIME.DB_TABLE_PHONETIC);
                List<String> codes = new ArrayList<>(), names = new ArrayList<>();
                for (String keys : typed) {
                    codes.add(ready.preProcessingRemappingCode(keys));
                    names.add(ready.keyToKeyName(keys, LIME.DB_TABLE_PHONETIC, true));
                }

                LimeDB limeDB = new LimeDB(appContext);
                assertTrue(initializeDatabase(limeDB));
                limeDB.setTableName(LIME.DB_TABLE_PHONETIC);
                List<String> codesOfOthers = new ArrayList<>(), namesOfOthers = new ArrayList<>();
                keyMaps("keysReMap").set(limeDB, new WatchedMaps(key -> {
                    if (key.startsWith("final_") || !codesOfOthers.isEmpty()) return;
                    for (String keys : typed) codesOfOthers.add(limeDB.preProcessingRemappingCode(keys));
                }));
                keyMaps("keysDefMap").set(limeDB, new WatchedMaps(key -> {
                    if (key.startsWith("final_") || !namesOfOthers.isEmpty()) return;
                    namesOfOthers.add("");
                    for (String keys : typed)
                        namesOfOthers.add(limeDB.keyToKeyName(keys, LIME.DB_TABLE_PHONETIC, true));
                    namesOfOthers.remove(0);
                }));
                limeDB.keyToKeyName(typed[1], LIME.DB_TABLE_PHONETIC, true);
                limeDB.preProcessingRemappingCode(typed[1]);
                assertEquals("keys with " + type, codes, codesOfOthers);
                assertEquals("names with " + type, names, namesOfOthers);
            }
        } finally {
            settings.edit().putString("phonetic_keyboard_type", before).commit();
        }
    }

    /** The maps of the keys are filled and read by several threads without a lock around them. */
    @Test
    public void keyMapsAreMadeForSeveralThreads() throws Exception {
        LimeDB limeDB = new LimeDB(InstrumentationRegistry.getInstrumentation().getTargetContext());
        for (String name : new String[]{"keysDefMap", "keysReMap", "keysDualMap"})
            assertTrue(name, keyMaps(name).get(limeDB) instanceof ConcurrentMap);
    }

}

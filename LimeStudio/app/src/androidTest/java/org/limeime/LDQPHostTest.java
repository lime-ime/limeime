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

import android.accessibilityservice.AccessibilityServiceInfo;
import android.app.Activity;
import android.app.Application;
import android.app.Instrumentation;
import android.app.UiAutomation;
import android.content.Context;
import android.content.SharedPreferences;
import android.database.Cursor;
import org.sqlite.database.sqlite.SQLiteDatabase;
import android.graphics.Bitmap;
import android.graphics.Rect;
import android.os.Bundle;
import android.os.ParcelFileDescriptor;
import android.os.SystemClock;
import android.view.InputDevice;
import android.view.MotionEvent;
import android.view.View;
import android.view.accessibility.AccessibilityNodeInfo;
import android.view.accessibility.AccessibilityWindowInfo;
import android.widget.TextView;

import androidx.preference.PreferenceManager;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.junit.After;
import org.junit.AfterClass;
import org.junit.Before;
import org.junit.BeforeClass;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.limeime.candidate.CandidateView;
import org.limeime.data.Mapping;
import org.limeime.keyboard.LIMEBaseKeyboard;
import org.limeime.keyboard.LIMEKeyboardBaseView;
import org.limeime.ui.LIMESettings;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.Callable;
import java.util.concurrent.atomic.AtomicReference;

/**
 * LD/QP regressions on the real keyboard: touches on visible keys and candidates, a client in
 * another process, then the rows in the LIME database. See docs/LDQP_REGRESSION_GATE.md.
 *
 * <p>Expected values are the agreed rules, not recordings of earlier behavior.
 *
 * <p>LIME 7 has the number of uses in {@code ngram}: a phrase has it with an empty context, a row of a table with {@code @#table/code}, and a
 * pair with its first word. The table still gets a row for a phrase that the user composed. The rules that differ from LIME 6 are in
 * docs/LIME7.md. The first result of a list teaches nothing if LIME knows the phrase already.
 */
@RunWith(AndroidJUnit4.class)
public class LDQPHostTest {
    private static final String IME = "org.limeime/.LIMEService";
    private static final String CLIENT = "org.limeime.test/org.limeime.LDQPHostActivity";

    /** Real readings and base scores from Database/phonetic.zip, in table order. */
    private static final Object[][] DICTIONARY = {
            {"bj3", "女", 11623}, {"c96", "孩", 3755}, {"cl3", "好", 41078}, {"j03", "晚", 2969},
            {"j3", "五", 5727}, {"s", "ㄋ", 0}, {"sm3", "女", 11623}, {"su3", "你", 43541},
            {"su6", "尼", 863}, {"u", "一", 120245}, {"wu0", "天", 27164},
    };

    private static final String CAPTURES = "/data/local/tmp/ldqp-captures";
    private static int captures;
    private static String mode;
    private static String table;

    private static Instrumentation instrumentation;
    private static UiAutomation automation;
    private static Context context;
    private static SQLiteDatabase db;
    private static Map<String, ?> savedPreferences;
    private static String savedIme;
    private static final String[] ANIMATIONS = {"window_animation_scale", "transition_animation_scale", "animator_duration_scale"};
    private static final String[] savedAnimations = new String[ANIMATIONS.length];

    @BeforeClass
    public static void enableKeyboard() throws Exception {
        instrumentation = InstrumentationRegistry.getInstrumentation();
        automation = instrumentation.getUiAutomation();
        context = instrumentation.getTargetContext();
        AccessibilityServiceInfo info = automation.getServiceInfo();
        info.flags |= AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS;
        automation.setServiceInfo(info);
        savedPreferences = PreferenceManager.getDefaultSharedPreferences(context).getAll();
        new org.limeime.limedb.LimeDB(context).getWritableDatabase();
        db = SQLiteDatabase.openDatabase(context.getDatabasePath("lime.db").getPath(), null,
                SQLiteDatabase.OPEN_READWRITE);
        db.execSQL("DROP TABLE IF EXISTS ldqp_backup");
        db.execSQL("DROP TABLE IF EXISTS ldqp_related");
        db.execSQL("DROP TABLE IF EXISTS ldqp_im");
        db.execSQL("DROP TABLE IF EXISTS ldqp_ngram");
        assertTrue("the first start of LIME 7", DBServer.getInstance(context).runFirstStart());
        db.execSQL("CREATE TABLE ldqp_ngram AS SELECT * FROM ngram WHERE userscore>0 OR customorder IS NOT NULL");
        db.execSQL("CREATE TABLE ldqp_backup AS SELECT * FROM phonetic");
        db.execSQL("CREATE TABLE ldqp_related AS SELECT * FROM related");
        db.execSQL("CREATE TABLE ldqp_im AS SELECT * FROM im");
        db.execSQL("DELETE FROM im WHERE code='phonetic'");
        db.execSQL("INSERT INTO im(code,title,desc) VALUES('phonetic','name','注音')");
        db.execSQL("INSERT INTO im(code,title,desc,keyboard) VALUES('phonetic','keyboard','注音','phonetic')");
        savedIme = shell("settings get secure default_input_method").trim();
        shell("rm -rf " + CAPTURES);
        shell("mkdir -p " + CAPTURES);
        shell("input keyevent KEYCODE_WAKEUP");
        shell("wm dismiss-keyguard");
        shell("ime enable " + IME);
        // A touch on a sliding keyboard hits another key.
        for (int i = 0; i < ANIMATIONS.length; i++) {
            savedAnimations[i] = shell("settings get global " + ANIMATIONS[i]).trim();
            shell("settings put global " + ANIMATIONS[i] + " 0");
        }
    }

    @AfterClass
    public static void restoreDevice() throws Exception {
        shell("input keyevent KEYCODE_HOME");
        for (int i = 0; i < ANIMATIONS.length; i++) {
            shell(savedAnimations[i].equals("null") ? "settings delete global " + ANIMATIONS[i]
                    : "settings put global " + ANIMATIONS[i] + " " + savedAnimations[i]);
        }
        if (savedIme != null && savedIme.contains("/")) shell("ime set " + savedIme);
        for (String[] pair : new String[][]{{"phonetic", "ldqp_backup"}, {"related", "ldqp_related"}, {"im", "ldqp_im"}}) {
            db.execSQL("DELETE FROM " + pair[0]);
            db.execSQL("INSERT INTO " + pair[0] + " SELECT * FROM " + pair[1]);
            db.execSQL("DROP TABLE " + pair[1]);
        }
        forgetUses();
        db.execSQL("INSERT OR REPLACE INTO ngram SELECT * FROM ldqp_ngram");
        db.execSQL("DROP TABLE ldqp_ngram");
        db.close();
        SharedPreferences.Editor editor = PreferenceManager.getDefaultSharedPreferences(context).edit().clear();
        for (Map.Entry<String, ?> entry : savedPreferences.entrySet()) {
            Object value = entry.getValue();
            if (value instanceof Boolean) editor.putBoolean(entry.getKey(), (Boolean) value);
            else if (value instanceof Integer) editor.putInt(entry.getKey(), (Integer) value);
            else if (value instanceof Long) editor.putLong(entry.getKey(), (Long) value);
            else if (value instanceof Float) editor.putFloat(entry.getKey(), (Float) value);
            else if (value instanceof String) editor.putString(entry.getKey(), (String) value);
        }
        assertTrue(editor.commit());
    }

    @Before
    public void reset() throws Exception {
        configure("phonetic", true);
        reset(new String[0][]);
    }

    @After
    public void leaveField() throws Exception {
        endInput();
        // The end of an input can still save its phrase. That must not reach the table of the next test.
        long version = -1, quiet = SystemClock.uptimeMillis();
        while (SystemClock.uptimeMillis() - quiet < 500) {
            try (Cursor cursor = db.rawQuery("PRAGMA data_version", null)) {
                assertTrue(cursor.moveToFirst());
                if (cursor.getLong(0) != version) quiet = SystemClock.uptimeMillis();
                version = cursor.getLong(0);
            }
            SystemClock.sleep(50);
        }
        restoreOtherTable();
    }

    /** Bugs 3, 4, 12, 22 and paths LD/QP: the pick takes only its own keys and both codes are saved. */
    @Test(timeout = 60000)
    public void tonedFrontPickKeepsSuffixAndSavesPhrase() throws Exception {
        startSession();
        type("su3cl3");
        assertEquals("ㄋㄧˇㄏㄠˇ", readingLine());
        assertTrue(candidates().toString(), candidates().contains("你"));
        pick("你");
        assertEquals("你cl3", text());
        assertEquals("好", candidates().get(0));
        pick("好");
        assertEquals("你好", text());
        endInput();
        expectLearned("你好/2");
    }

    /** Bug 4. */
    @Test(timeout = 60000)
    public void shortSuffixSurvivesFrontPick() throws Exception {
        startSession();
        type("suc");
        pick("你");
        assertEquals("你c", text());
    }

    /** Bug 10: the old front must not stay in the list for the rest. More rows would hide it. */
    @Test(timeout = 60000)
    public void frontPickDropsRuntimeHistory() throws Exception {
        db.execSQL("DELETE FROM phonetic WHERE word NOT IN ('你','好','天')");
        startSession();
        type("suclwu0");
        pick("你");
        assertEquals("你clwu0", text());
        List<String> list = candidates();
        // A phrase for all keys is before the first character.
        assertEquals(Arrays.asList("好天", "好"), list.subList(0, 2));
        for (String word : list) assertFalse(list.toString(), word.startsWith("你"));
    }

    /** Bug 11: an erased remainder closes the open phrase. */
    @Test(timeout = 60000)
    public void backspaceToEmptyClosesPhrase() throws Exception {
        startSession();
        type("suclwu0");
        pick("你");
        backspace(5);
        assertEquals("你", text());
        type("wu0");
        pick("天");
        assertEquals("你天", text());
        endInput();
        waitForScore("wu0", "天", 1);
        expectLearned();
    }

    /** Bug 2 plus QP recall: the picked reading is saved, not the first row of the character. */
    @Test(timeout = 60000)
    public void pickedReadingIsLearnedAndRecalled() throws Exception {
        configure("phonetic", false);
        startSession();
        type("smc9");
        pick("女");
        assertEquals("女c9", text());
        type("6");
        pick("孩");
        endInput();
        expectLearned("女孩/2");
        startSession();
        type("sc");
        assertEquals("女孩", candidates().get(0));
    }

    /** Bug 1: learning an existing phrase again raises its score. */
    @Test(timeout = 60000)
    public void repeatedPhraseRaisesScore() throws Exception {
        configure("phonetic", false);
        for (int round = 1; round <= 2; round++) {
            startSession();
            type("su3cl3");
            pick("你");
            pick("好");
            endInput();
            expectPhrases("你好/" + (round * 2));
        }
    }

    /** Bug 9: one standard row for every tone spelling, found with smart input on and off. */
    @Test(timeout = 90000)
    public void runtimePhraseIsFoundByBothSpellings() throws Exception {
        startSession();
        type("su3cl3");
        assertEquals("你好", candidates().get(0));
        pick("你好");
        assertEquals("你好", text());
        endInput();
        // The model has 你好, so its pick needs no row and no count.
        expectLearned();
        for (boolean smart : new boolean[]{true, false}) {
            configure("phonetic", smart);
            for (String spelling : new String[]{"su3cl3", "sucl"}) {
                startSession();
                type(spelling);
                assertEquals(spelling + " smart=" + smart, "你好", candidates().get(0));
                // The line shows what was typed.
                assertEquals(spelling + " smart=" + smart,
                        spelling.equals("sucl") ? "ㄋㄧㄏㄠ" : "ㄋㄧˇㄏㄠˇ", readingLine());
            }
        }
        expectLearned();
    }

    /** Bug 13 control: a repeated input still learns its phrase. */
    @Test(timeout = 60000)
    public void repeatedInputStillLearns() throws Exception {
        startSession();
        // No source has 你好天, so LIME built it and its pick counts.
        type("suclwu0");
        backspace(7);
        assertEquals("", text());
        type("suclwu0");
        pick("你好天");
        endInput();
        expectPhrases("你好天/1");
    }

    /** Bug 15: equal LD and QP codes are written once. */
    @Test(timeout = 60000)
    public void equalCodesAreSavedOnce() throws Exception {
        configure("phonetic", false);
        startSession();
        type("uj");
        pick("一");
        assertEquals("一j", text());
        pick("五");
        endInput();
        expectLearned("一五/2");
    }

    /** Bug 23 control: a learned phrase starts a longer runtime phrase. */
    @Test(timeout = 60000)
    public void learnedPhraseExtends() throws Exception {
        reset(new String[][]{{"sucl", "你好"}});
        startSession();
        type("suclwu0");
        assertEquals("你好天", candidates().get(0));
    }

    /** End of input closes an open phrase. */
    @Test(timeout = 60000)
    public void endInputDiscardsOpenPhrase() throws Exception {
        startSession();
        type("sucl");
        pick("你");
        assertEquals("你cl", text());
        endInput();
        startSession();
        type("wu0");
        pick("天");
        endInput();
        waitForScore("wu0", "天", 1);
        expectLearned();
    }

    /** Control for the next two: two picks become a pair of related words, and a frequent pair becomes a phrase. */
    @Test(timeout = 60000)
    public void endInputLearnsThePair() throws Exception {
        pickFrequentPair();
        endInput();
        expectPairLearned();
    }

    /** The user types and opens LIME before the field has ended. LIME runs in the process of the keyboard. */
    @Test(timeout = 90000)
    public void openingLimeKeepsThePair() throws Exception {
        pickFrequentPair();
        openLime();
        expectPairLearned();
    }

    /** The same with the settings in the menu of the keyboard. */
    @Test(timeout = 90000)
    public void openingTheSettingsOfTheKeyboardKeepsThePair() throws Exception {
        pickFrequentPair();
        Method launch = LIMEService.class.getDeclaredMethod("launchPreference");
        launch.setAccessible(true);
        onMain(() -> launch.invoke(service()));
        waitForLime();
        expectPairLearned();
    }

    /** The last word of one field and the first word of the next one are no pair, with and without LIME in between. */
    @Test(timeout = 120000)
    public void picksOfTwoFieldsAreNoPair() throws Exception {
        for (boolean lime : new boolean[]{false, true}) {
            startSession();
            type("su3");
            pick("你");
            if (lime) {
                openLime();
            }
            endInput();
            openField();
            type("cl3");
            pick("好");
            endInput();
            waitForScore("cl3", "好", lime ? 2 : 1);
            SystemClock.sleep(800);
            assertEquals("with LIME in between: " + lime, 0, pairScore());
        }
        expectLearned();
    }

    /** Android can end a keyboard service without the end of its input. The next service learns what is left. */
    @Test(timeout = 90000)
    public void newKeyboardServiceLearnsThePicksThatAreLeft() throws Exception {
        startSession();
        endInput();
        usePair("你", "好", 20);
        shell("input keyevent KEYCODE_HOME");
        shell("ime disable " + IME);
        waitForServiceEnd();
        SearchServer left = new SearchServer(context);
        for (String[] pick : new String[][]{{"su3", "你"}, {"cl3", "好"}}) {
            Mapping mapping = new Mapping();
            mapping.setCode(pick[0]);
            mapping.setWord(pick[1]);
            mapping.setExactMatchToCodeRecord();
            left.learnRelatedPhraseAndUpdateScore(mapping);
        }
        SystemClock.sleep(800);
        assertEquals("nothing is learned before the next service", 20, pairScore());
        shell("ime enable " + IME);
        shell("ime set " + IME);
        openField();
        // The keyboard is open and no input has ended.
        expectPairLearned();
    }

    /** One more pick of this pair makes it a phrase. */
    private static void pickFrequentPair() throws Exception {
        usePair("你", "好", 20);
        startSession();
        type("su3");
        pick("你");
        type("cl3");
        pick("好");
        assertEquals("你好", text());
        waitForScore("cl3", "好", 1);
        assertEquals("the pair is learned only at the end", 20, pairScore());
    }

    /**
     * During a test, LIMESettings makes no SearchServer (isRunningInTestMode), so this makes it at the same moment as
     * the installed app does. Without it these tests would pass for nothing.
     */
    private static void openLime() throws Exception {
        AtomicReference<SearchServer> made = new AtomicReference<>();
        Application app = (Application) context.getApplicationContext();
        Application.ActivityLifecycleCallbacks callbacks = new Application.ActivityLifecycleCallbacks() {
            @Override public void onActivityCreated(Activity activity, Bundle state) {
                if (activity instanceof LIMESettings) made.set(new SearchServer(activity));
            }
            @Override public void onActivityStarted(Activity activity) {}
            @Override public void onActivityResumed(Activity activity) {}
            @Override public void onActivityPaused(Activity activity) {}
            @Override public void onActivityStopped(Activity activity) {}
            @Override public void onActivitySaveInstanceState(Activity activity, Bundle state) {}
            @Override public void onActivityDestroyed(Activity activity) {}
        };
        app.registerActivityLifecycleCallbacks(callbacks);
        try {
            shell("am start -W -f 0x10008000 -n org.limeime/.ui.LIMESettings");
            waitForLime();
        } finally {
            app.unregisterActivityLifecycleCallbacks(callbacks);
        }
        assertNotNull("LIME was not opened anew", made.get());
    }

    private static void waitForLime() throws Exception {
        waitFor("LIME is on the screen", () -> {
            AccessibilityNodeInfo root = automation.getRootInActiveWindow();
            return root != null && "org.limeime".contentEquals(root.getPackageName()) && !service().isInputViewShown();
        });
    }

    private static void expectPairLearned() throws Exception {
        waitFor("the pair is learned, score=" + pairScore(), () -> pairScore() == 21);
        expectLearned("你好/2");
    }

    private static int pairScore() {
        try (Cursor cursor = db.rawQuery("SELECT userscore FROM ngram WHERE context='你' AND word='好'", null)) {
            return cursor.moveToFirst() ? cursor.getInt(0) : 0;
        }
    }

    /** Bugs 3 and 8 on ETEN 41. */
    @Test(timeout = 90000)
    public void etenKeepsSuffixAndSavesStandardKeys() throws Exception {
        configure("eten", true);
        startSession();
        type("ne3hz3");
        assertEquals("你好", candidates().get(0));
        pick("你");
        assertEquals("你hz3", text());
        assertEquals("好", candidates().get(0));
        backspace(3);
        type("ne3hz3");
        pick("你");
        pick("好");
        endInput();
        expectLearned("你好/2");
        startSession();
        type("ne3hz3");
        assertEquals("ㄋㄧˇㄏㄠˇ", readingLine());
    }

    /** Bugs 8 and 14. Since LIME 7 the layouts with two meanings of a key have LD too: a pick leaves the other keys. */
    @Test(timeout = 90000)
    public void hsuReadsTonesAndHasLD() throws Exception { dualLayout("hsu", "nefhwf", "nehw"); }

    @Test(timeout = 90000)
    public void eten26ReadsTonesAndHasLD() throws Exception { dualLayout("eten26", "nejhzj", "nehz"); }

    private void dualLayout(String layout, String toned, String plain) throws Exception {
        configure(layout, true);
        startSession();
        type(plain);
        pick("你");
        assertEquals("你" + plain.substring(2), text());
        pick("好");
        assertEquals("你好", text());
        type(toned);
        assertEquals("你好", candidates().get(0));
        pick("你好");
        assertEquals("你好你好", text());
        endInput();
        expectLearned("你好/2");
    }

    /** 尼孩, because the model has no such phrase. Review 1: the phrase replaces the lists of the same input that this keyboard process already has. */
    @Test(timeout = 90000)
    public void learnedPhraseAppearsWithoutRestart() throws Exception {
        for (String[] input : new String[][]{{"phonetic", "su6c96", "suc9"}, {"eten", "ne2hi2", "nehi"}}) {
            configure(input[0], false);
            reset(new String[0][]);
            startSession();
            for (int i = 2; i >= 1; i--) {
                type(input[i]);
                assertFalse(candidates().toString(), candidates().contains("尼孩"));
                if (i == 2) backspace(input[i].length());
            }
            pick("尼");
            pick("孩");
            endInput();
            expectLearned("尼孩/2");
            openField();
            for (int i = 1; i <= 2; i++) {
                type(input[i]);
                assertEquals(input[i], "尼孩", candidates().get(0));
                backspace(input[i].length());
            }
            endInput();
        }
    }

    /** Review 2: every way to cancel the rest of an input closes the open phrase, like Backspace does. */
    @Test(timeout = 90000)
    public void cancelledInputClosesPhrase() throws Exception {
        for (String exit : new String[]{"dismiss", "back", "english"}) {
            reset(new String[0][]);
            startSession();
            type("suclwu0");
            pick("你");
            if (exit.equals("dismiss")) touch(center(org.limeime.R.id.candidate_dismiss));
            else if (exit.equals("back")) shell("input keyevent KEYCODE_BACK");
            else tapKey(LIMEService.KEYCODE_SWITCH_TO_ENGLISH_MODE);
            waitFor(exit, () -> readingLine().isEmpty());
            settle();
            record("cancel-" + exit);
            if (exit.equals("english")) {
                tapKey(LIMEService.KEYCODE_SWITCH_TO_IM_MODE);
                settle();
            }
            // Back closes the candidates but leaves the keys in the field until the next key.
            String before = exit.equals("back") ? "你" : text();
            tapKey('w');
            waitFor("key w after " + exit, () -> (before + "w").equals(text()));
            type("u0");
            pick("天");
            assertEquals(exit, before + "天", text());
            endInput();
            waitForScore("wu0", "天", 1);
            expectLearned();
        }
    }

    /**
     * Review 2: a key that is no root of the table ends the input. A highlighted candidate is the last pick
     * of the phrase. If keys are left after it, as in abcd, the phrase ends there and the next pick does not join it.
     * LIME knows no 金鱻, so 金 is the highlighted candidate of cd.
     */
    @Test(timeout = 120000)
    public void otherKeyClosesPhrase() throws Exception {
        otherTable("cj", "cjnum", "ab", "明", "a", "日", "b", "月", "c", "金", "d", "鱻");
        String[][] inputs = {{"abz", "z"}, {"abc", "c", "abc/明金/1"}, {"abcd", "cd", "abc/明金/1"}};
        for (String[] input : inputs) {
            startSession();
            type(input[0]);
            pick("明");
            assertEquals("明" + input[1], text());
            tapKey('1');
            waitFor("key 1", () -> text().endsWith("1"));
            assertTrue(text(), text().startsWith(input.length == 2 ? "明z" : "明金"));
            settle();
            type("a");
            pick("日");
            endInput();
            List<String> expected = input.length == 2 ? Collections.emptyList()
                    : Collections.singletonList(input[0].equals("abc") ? "明金/2" : "明金/4");
            long end = SystemClock.uptimeMillis() + 5000;
            while (!learned().equals(expected) && SystemClock.uptimeMillis() < end) SystemClock.sleep(50);
            // A wrong phrase is written later than the right one.
            SystemClock.sleep(1000);
            assertEquals(input[0], expected, learned());
            assertEquals(input[0], input[0].equals("abz") ? Collections.emptyList()
                    : Collections.singletonList("明金/" + (input[0].equals("abc") ? 2 : 4)), phrases());
        }
    }

    /** Review 5: EZ has one alias key, not two readings per key. A front pick keeps the rest, like on iOS. */
    @Test(timeout = 60000)
    public void ezFrontPickKeepsRest() throws Exception {
        otherTable("ez", "ez", "vb", "好", "oy", "天");
        startSession();
        type("vboy");
        pick("好");
        assertEquals("好oy", text());
        pick("天");
        assertEquals("好天", text());
        endInput();
        expectLearned("好天/2");
    }

    /** Review 3: the runtime phrase of ETEN takes its own keys only. */
    @Test(timeout = 60000)
    public void etenRuntimePhraseKeepsLaterKeys() throws Exception {
        configure("eten", true);
        db.execSQL("DELETE FROM phonetic WHERE word NOT IN ('你','好','天')");
        startSession();
        type("ne3hz3t");
        pick("你好");
        assertEquals("你好t", text());
    }

    /** Review 4: the first character stays if only a later one has a tone. */
    @Test(timeout = 60000)
    public void frontStaysWhenOnlyLaterToneIsTyped() throws Exception {
        for (String[] input : new String[][]{{"suc3", "c3"}, {"sucl3", "cl3"}, {"sucl3wu0", "cl3wu0"}}) {
            startSession();
            type(input[0]);
            pick("你");
            assertEquals("你" + input[1], text());
        }
    }

    /** Review 6: a pick never lowers a saved row. */
    @Test(timeout = 60000)
    public void runtimePickKeepsHigherScore() throws Exception {
        reset(new String[][]{{"sc", "你好"}});
        db.execSQL("UPDATE phonetic SET score=30 WHERE word='你好'");
        startSession();
        type("su3cl3");
        pick("你好");
        endInput();
        expectTableLearned("sc/你好/30");
    }

    /** Owner reports 1 and 2, with the real 注音連打 dictionary: LD of 植物, then the whole phrase in one pick. */
    @Test(timeout = 180000)
    public void dictionaryPhraseTakesItsKeysAndFrontStays() throws Exception {
        configure("phonetic", false);
        importDictionary();
        startSession();
        type("56j4");
        assertTrue("植 is not in the first list: " + candidates(), candidates().contains("植"));
        reveal("植");
        pick("植");
        assertEquals("植j4", text());
        pick("物");
        assertEquals("植物", text());
        endInput();
        expectPhrases("植物/2");
        openField();
        for (String[] input : new String[][]{{"56j4", ""}, {"56j", ""}, {"56j4w", "w"}}) {
            String before = text();
            type(input[0]);
            reveal("植物");
            pick("植物");
            assertEquals(input[0], before + "植物" + input[1], text());
            backspace(input[1].length());
        }
    }

    /** Second review H1: the first space becomes a part of the input, the second one picks the first candidate. */
    @Test(timeout = 300000)
    public void spaceTwicePicksFirstCandidate() throws Exception {
        configure("phonetic", false);
        importDictionary();
        for (boolean smart : new boolean[]{false, true}) {
            configure("phonetic", smart);
            startSession();
            for (String[] input : new String[][]{{"56j4", "植物"}, {"su3cl3", "你好"}, {"sucl", "你好"}, {"su3", "你"}, {"wu0", "天"}}) {
                String before = text();
                type(input[0] + " ");
                assertEquals(input[0], input[1], candidates().get(0));
                tapKey(' ');
                waitFor("second space after " + input[0], () -> (before + input[1]).equals(text()));
                settle();
            }
            // After a front pick, the rest keeps the space.
            String before = text();
            type("56j4 ");
            pick("植");
            assertEquals(before + "植j4 ", text());
            tapKey(' ');
            waitFor("the rest is picked", () -> !text().contains("j4"));
            String phrase = text().substring(before.length());
            endInput();
            expectPhrases(phrase + "/" + (smart ? 4 : 2));
        }
    }

    /** Third review: two spaces commit the word that was highlighted before them, however fast they are typed. */
    @Test(timeout = 300000)
    public void fastSpacesPickHighlightedCandidate() throws Exception {
        configure("phonetic", false);
        importDictionary();
        for (boolean smart : new boolean[]{false, true}) {
            configure("phonetic", smart);
            startSession();
            for (String[] input : new String[][]{{"ej/ru", "攻擊"}, {"15", "幫助"}, {"su", "你"}, {"sucl", "你好"}, {"56j4", "植物"}}) {
                for (boolean fast : new boolean[]{true, false}) {
                    String before = text();
                    type(input[0]);
                    assertEquals(input[0], input[1], candidates().get(0));
                    tapKey(' ');
                    if (!fast) {
                        settle();
                        assertEquals(input[0] + " and a space", input[1], candidates().get(0));
                    }
                    tapKey(' ');
                    waitFor((fast ? "fast" : "slow") + " spaces after " + input[0], () -> (before + input[1]).equals(text()));
                    settle();
                }
            }
            endInput();
        }
    }

    /** Fourth review: the same with phrases that only the model has. LIME 6 gave 國華 for eji6cj84. */
    @Test(timeout = 300000)
    public void spaceKeepsRuntimePhrase() throws Exception {
        configure("phonetic", true);
        for (boolean fast : new boolean[]{false, true}) {
            importDictionary("phonetic.zip", 30000);
            startSession();
            for (String[] input : new String[][]{{"sucl", "你好"}, {"eji6cj84", "國畫"}}) {
                String before = text();
                type(input[0]);
                assertEquals(input[0], input[1], candidates().get(0));
                tapKey(' ');
                if (!fast) {
                    settle();
                    assertEquals(input[0] + " and a space", input[1], candidates().get(0));
                    backspace(1);
                    assertEquals(input[0] + " after Backspace", input[1], candidates().get(0));
                    type(" ");
                    assertEquals(input[0] + " and a space again", input[1], candidates().get(0));
                }
                tapKey(' ');
                waitFor((fast ? "fast" : "slow") + " spaces after " + input[0], () -> (before + input[1]).equals(text()));
                settle();
            }
            // A first tone builds its own phrase, and the next space picks it.
            // 油汙 has the typed reading of u.6j. 由於 needs another reading of 於, so it comes after (lime-core #13, rule 2).
            for (String[] input : new String[][]{{"wk4fm ", "特區"}, {"u.6j ", "油汙"}, {"u.6m6", "由於"}, {"w9 vu84", "台下"}, {"rup su06", "今年"}, {"ej/ d9 n94", "公開賽"}, {"zo c;6mp6", "飛行員"}}) {
                String before = text();
                type(input[0]);
                assertEquals(input[0], input[1], candidates().get(0));
                if (!input[0].endsWith(" ")) type(" ");
                tapKey(' ');
                waitFor("space after " + input[0], () -> (before + input[1]).equals(text()));
                settle();
            }
            endInput();
            SystemClock.sleep(800);
            try (Cursor c = db.rawQuery("SELECT count(*) FROM phonetic WHERE code LIKE '% %'", null)) {
                assertTrue(c.moveToFirst());
                assertEquals("codes with a space", 0, c.getInt(0));
            }
        }
    }

    /** A tone that is typed over: cl6 and then 3 is searched as cl3. The typed keys stay in the field. */
    @Test(timeout = 300000)
    public void lastToneCounts() throws Exception {
        for (boolean smart : new boolean[]{false, true}) {
            configure("phonetic", smart);
            importDictionary("phonetic.zip", 30000);
            startSession();
            type("cl63");
            assertEquals("ㄏㄠˊˇ", readingLine());
            assertEquals("好", candidates().get(0));
            backspace(1);
            assertEquals("cl6", text());
            assertEquals("號", candidates().get(0));
            type("3");
            pick("好");
            assertEquals("好", text());
            type("su3cl63");
            assertEquals("你好", candidates().get(0));
            pick("你");
            assertEquals("好你cl63", text());
            expectFirst("好");
            pick("好");
            assertEquals("好你好", text());
            // ㄋㄧ˙ has no character, so 你 stays within reach.
            type("su37");
            assertTrue(candidates().toString(), candidates().contains("你"));
            backspace(4);
            if (smart) {
                type("su63cl3");
                pick("你好");
                assertEquals("好你好你好", text());
            }
            endInput();
            waitFor("learned phrase in ngram", () -> {
                try (Cursor c = db.rawQuery("SELECT userscore FROM ngram WHERE context='' AND word='你好'", null)) {
                    return c.moveToFirst() && c.getInt(0) > 0;
                }
            });
            try (Cursor c = db.rawQuery("SELECT count(*) FROM phonetic WHERE word='你好' AND basescore IS NULL AND score>0", null)) {
                assertTrue(c.moveToFirst());
                assertEquals("a new phrase has no learned table row", 0, c.getInt(0));
            }
        }
    }

    /** Second review M1: a picked phrase moves up for the next toned input of the same keyboard process, at every pick. */
    @Test(timeout = 180000)
    public void pickedPhraseMovesUp() throws Exception {
        configure("phonetic", false);
        importDictionary();
        startSession();
        String[] picks = {"職務", "植物", "植物"};
        int[] scores = {1, 1, 2};
        for (int i = 0; i < picks.length; i++) {
            type("56j4");
            if (i == 1) assertEquals("職務", candidates().get(0));
            pick(picks[i]);
            waitForScore("5j", picks[i], scores[i]);
            SystemClock.sleep(800);
        }
        type("56j4");
        assertEquals("植物", candidates().get(0));
        // A phrase that is longer than the input takes all of it.
        backspace(4);
        String before = text();
        type("wu3m4cj");
        pick("體育會");
        assertEquals(before + "體育會", text());
    }

    /** A tap, two spaces and Enter all count the use in the table. lime-core needs it there for the order of the next input. */
    @Test(timeout = 180000)
    public void everyWayToTakeAPhraseCounts() throws Exception {
        configure("phonetic", false);
        importDictionary();
        startSession();
        type("56j4");
        pick("職務");
        waitForScore("5j", "職務", 1);
        SystemClock.sleep(800);
        for (int score = 2; score <= 3; score++) {
            String before = text();
            type(score == 2 ? "56j4 " : "56j4");
            assertEquals("職務", candidates().get(0));
            tapKey(score == 2 ? ' ' : '\n');
            waitFor(score == 2 ? "Space" : "Enter", () -> (before + "職務").equals(text()));
            waitForScore("5j", "職務", score);
            SystemClock.sleep(800);
        }
    }

    /** After a pick from the scrolled strip, Enter takes the first candidate and not the one at the old scroll position. */
    @Test(timeout = 90000)
    public void enterTakesFirstCandidateAfterScrolledPick() throws Exception {
        configure("phonetic", false);
        importDictionary();
        startSession();
        type("su3cl3");
        // One swipe away: the old scroll position is still inside the next list.
        reveal("柅");
        assertTrue("the strip did not scroll", onMain(() -> candidateView().getScrollX()) > 0);
        pick("柅");
        assertEquals("柅cl3", text());
        String first = candidates().get(0);
        // Index 0 is the typed code.
        assertEquals("highlighted candidate", 1, (int) get(candidateView(), CandidateView.class, "mSelectedIndex", Integer.class));
        tapKey('\n');
        waitFor("Enter", () -> !text().endsWith("cl3"));
        assertEquals("柅" + first, text());
        endInput();
        waitForScore("cl3", first, 1);
        List<String> scored = new ArrayList<>();
        try (Cursor cursor = db.rawQuery("SELECT DISTINCT word FROM phonetic WHERE " + uses("phonetic") + " > 0 AND length(word) = 1", null)) {
            while (cursor.moveToNext()) scored.add(cursor.getString(0));
        }
        assertEquals(Collections.singletonList(first), scored);
    }

    /** The main scenarios once more, with thousands of competing rows. */
    @Test(timeout = 180000)
    public void dictionaryMainScenarios() throws Exception {
        configure("phonetic", false);
        importDictionary();
        usePair("好", "像", 2);
        usePair("好", "處", 1);
        startSession();
        type("su3cl3");
        assertEquals("你好", candidates().get(0));
        pick("你");
        assertEquals("你cl3", text());
        pick("好");
        assertEquals("你好", text());
        expectFirst("像");
        type("smc9");
        pick("女");
        assertEquals("你好女c9", text());
        expectFirst("還");
        backspace(2);
        type("sm3c96");
        pick("女");
        assertEquals("你好女女c96", text());
        expectFirst("還");
        pick("孩");
        endInput();
        // The erased rest closed its phrase, so 女孩 is learned once.
        expectPhrases("你好/2", "女孩/2");
        openField();
        String before = text();
        for (String spelling : new String[]{"su3cl3", "sucl", "su3cl", "sucl3"}) {
            type(spelling);
            pick("你好");
            assertEquals(spelling, before + "你好", text());
            before = text();
        }
    }

    /** Issue 235 on the real keyboard: Space, Enter, a symbol key and the end key write the same guess. */
    @Test(timeout = 300000)
    public void everyKeyWritesTheSameGuess() throws Exception {
        otherTable("array10", "phonenum");
        importDictionary("array10.zip", "array10", 20000);
        db.execSQL("INSERT INTO im(code,title,desc) VALUES('array10','limeendkey',';')");
        db.execSQL("INSERT INTO related SELECT * FROM ldqp_related");
        SharedPreferences prefs = PreferenceManager.getDefaultSharedPreferences(context);
        for (boolean smart : new boolean[]{false, true}) {
            assertTrue(prefs.edit().putBoolean("smart_chinese_input", smart).commit());
            startSession();
            for (String[] input : new String[][]{{"12345", "12345"}, {"0912345678", "0912345678"}, {"38783", "測"}}) {
                for (char key : new char[]{' ', '\n', '?', ';'}) {
                    String before = text();
                    type(input[0]);
                    onMain(() -> {
                        service().onKey(key, null);
                        return null;
                    });
                    settle();
                    String expected = before + input[1] + (key == '?' || key == ';' ? String.valueOf(key) : "");
                    waitFor(input[0] + " and key " + (int) key + ", smart=" + smart, () -> expected.equals(text()));
                }
            }
        }
        // The weak phrase is still on offer, and a pick makes it the first choice from then on.
        // lime-core #13 joins parts only if each step is a known pair.
        usePair("㔿", "十", 1);
        usePair("十", "石", 1);
        startSession();
        type("12345");
        reveal("㔿十石");
        pick("㔿十石");
        expectPhrases("㔿十石/1");
        for (boolean smart : new boolean[]{false, true}) {
            assertTrue(prefs.edit().putBoolean("smart_chinese_input", smart).commit());
            startSession();
            type("12345");
            onMain(() -> {
                service().onKey(' ', null);
                return null;
            });
            waitFor("learned phrase, smart=" + smart, () -> "㔿十石".equals(text()));
        }
    }

    // Keyboard

    private static void configure(String layout, boolean smart) {
        table = "phonetic";
        mode = layout + (smart ? "-smart" : "-plain");
        SharedPreferences prefs = PreferenceManager.getDefaultSharedPreferences(context);
        assertTrue(prefs.edit().putString("phonetic_keyboard_type", layout).putString("keyboard_list", table)
                .putBoolean("smart_chinese_input", smart).putBoolean("learn_phrase", true)
                .putBoolean("candidate_suggestion", true).putString("similiar_list", "20").commit());
        assertEquals(layout, prefs.getString("phonetic_keyboard_type", null));
        assertEquals(smart, prefs.getBoolean("smart_chinese_input", !smart));
    }

    /**
     * A new client and a new keyboard service with empty caches. The instrumentation shares the
     * LIME process, so the process itself cannot restart here.
     */
    private static void startSession() throws Exception {
        shell("input keyevent KEYCODE_HOME");
        shell("ime disable " + IME);
        waitForServiceEnd();
        new SearchServer(context).initialCache();
        shell("ime enable " + IME);
        shell("ime set " + IME);
        openField();
    }

    /**
     * Android takes the service off its list first and ends its last input after that, in the same step of the main
     * thread. A pick made in between would still be learned by the old service.
     */
    private static void waitForServiceEnd() throws Exception {
        waitFor("old keyboard service", () -> service() == null);
        instrumentation.runOnMainSync(() -> { });
    }

    /** A new client in the same keyboard process, with every cache as the last input left it. */
    private static void openField() throws Exception {
        shell("am start -W -f 0x10008000 -n " + CLIENT);
        waitFor("client", () -> field() != null);
        SystemClock.sleep(300);
        for (int attempt = 1; ; attempt++) {
            Rect bounds = new Rect();
            field().getBoundsInScreen(bounds);
            touch(new int[]{bounds.centerX(), bounds.centerY()});
            waitFor("LIME keyboard", () -> {
                View keys = service() == null ? null : get(service(), LIMEService.class, "mInputView", View.class);
                return keys != null && keys.isShown() && keys.getWidth() > 0 && text() != null;
            });
            waitForStillScreen();
            if (isKeyboardInPlace()) break;
            // Android can draw the window below its frame if the candidate strip appears during the
            // show animation. This is no LD/QP matter. Open the keyboard again.
            assertTrue("the keyboard stays below its frame", attempt < 4);
            android.util.Log.w("LDQPHostTest", "keyboard below its frame, attempt " + attempt);
            shell("input keyevent KEYCODE_BACK");
            waitFor("hidden keyboard", () -> !service().isInputViewShown());
            waitForStillScreen();
        }
        instrumentation.waitForIdleSync();
    }

    private static void waitForStillScreen() {
        Bitmap previous = null;
        long end = SystemClock.uptimeMillis() + 15000;
        for (int stable = 0; stable < 5; ) {
            assertTrue("the keyboard keeps moving", SystemClock.uptimeMillis() < end);
            Bitmap screen = automation.takeScreenshot();
            int top = screen.getHeight() * 3 / 5; // Below the blinking cursor.
            Bitmap now = Bitmap.createBitmap(screen, 0, top, screen.getWidth(), screen.getHeight() - top)
                    .copy(Bitmap.Config.ARGB_8888, false);
            stable = now.sameAs(previous) ? stable + 1 : 0;
            previous = now;
            SystemClock.sleep(100);
        }
    }

    private static boolean isKeyboardInPlace() throws Exception {
        int[] origin = new int[2];
        onMain(() -> {
            get(service(), LIMEService.class, "mInputView", View.class).getRootView().getLocationOnScreen(origin);
            return null;
        });
        for (AccessibilityWindowInfo window : automation.getWindows()) {
            if (window.getType() != AccessibilityWindowInfo.TYPE_INPUT_METHOD) continue;
            Rect visible = new Rect();
            window.getBoundsInScreen(visible);
            return visible.top == origin[1];
        }
        return false;
    }

    private static LIMEService service() throws Exception {
        Class<?> type = Class.forName("android.app.ActivityThread");
        Object thread = type.getMethod("currentActivityThread").invoke(null);
        Field field = type.getDeclaredField("mServices");
        field.setAccessible(true);
        for (Object service : new ArrayList<>(((Map<?, ?>) field.get(thread)).values())) {
            if (service instanceof LIMEService) return (LIMEService) service;
        }
        return null;
    }

    private static <T> T get(Object owner, Class<?> type, String name, Class<T> result) throws Exception {
        Field field = type.getDeclaredField(name);
        field.setAccessible(true);
        return result.cast(field.get(owner));
    }

    private static <T> T onMain(Callable<T> action) throws Exception {
        AtomicReference<T> result = new AtomicReference<>();
        AtomicReference<Throwable> error = new AtomicReference<>();
        instrumentation.runOnMainSync(() -> {
            try {
                result.set(action.call());
            } catch (Throwable e) {
                error.set(e);
            }
        });
        if (error.get() != null) throw new AssertionError(error.get());
        return result.get();
    }

    private static void type(String input) throws Exception {
        for (char key : input.toCharArray()) {
            String before = text();
            tapKey(key);
            waitFor("key " + key + " after " + before, () -> (before + key).equals(text()));
        }
        settle();
        record("type-" + input);
    }

    private static void backspace(int count) throws Exception {
        for (int i = 0; i < count; i++) {
            String before = text();
            tapKey(LIMEBaseKeyboard.KEYCODE_DELETE);
            waitFor("Backspace after " + before, () -> before.substring(0, before.length() - 1).equals(text()));
        }
        settle();
        record("backspace-" + count);
    }

    private static void tapKey(int code) throws Exception {
        touch(keyPosition(code));
    }

    private static int[] keyPosition(int code) throws Exception {
        return onMain(() -> {
            LIMEKeyboardBaseView view = get(service(), LIMEService.class, "mInputView", LIMEKeyboardBaseView.class);
            int[] origin = new int[2];
            view.getLocationOnScreen(origin);
            for (LIMEBaseKeyboard.Key key : view.getKeyboard().getKeys()) {
                if (key.codes[0] == code) {
                    return new int[]{origin[0] + view.getPaddingLeft() + key.x + key.width / 2,
                            origin[1] + view.getPaddingTop() + key.y + key.height / 2};
                }
            }
            throw new AssertionError("no visible key " + code);
        });
    }

    private static int[] center(int id) throws Exception {
        return onMain(() -> {
            View view = get(service(), LIMEService.class, "mInputView", View.class).getRootView().findViewById(id);
            assertTrue("hidden button", view != null && view.isShown());
            int[] origin = new int[2];
            view.getLocationOnScreen(origin);
            return new int[]{origin[0] + view.getWidth() / 2, origin[1] + view.getHeight() / 2};
        });
    }

    /** Scrolls the strip like a user until the word is visible. The first scroll loads the full list. */
    private static void reveal(String word) throws Exception {
        for (int swipes = 0; swipes < 40; swipes++) {
            int[] strip = onMain(() -> {
                CandidateView view = candidateView();
                List<?> list = get(view, CandidateView.class, "mSuggestions", List.class);
                int[] x = get(view, CandidateView.class, "mWordX", int[].class);
                int[] width = get(view, CandidateView.class, "mWordWidth", int[].class);
                for (int i = 0; i < list.size() && i < x.length; i++) {
                    if (!word.equals(((Mapping) list.get(i)).getWord())) continue;
                    int center = x[i] + width[i] / 2 - view.getScrollX();
                    if (width[i] > 0 && center > 0 && center < view.getWidth()) return null;
                }
                int[] origin = new int[2];
                view.getLocationOnScreen(origin);
                return new int[]{origin[0] + 60, origin[0] + view.getWidth() - 60, origin[1] + view.getHeight() / 2};
            });
            if (strip == null) return;
            long down = SystemClock.uptimeMillis();
            for (int step = 0; step <= 14; step++) {
                // The finger rests at the end, so the strip does not fling past the word.
                int x = strip[1] + (strip[0] - strip[1]) * Math.min(step, 10) / 10;
                int action = step == 0 ? MotionEvent.ACTION_DOWN : step == 14 ? MotionEvent.ACTION_UP : MotionEvent.ACTION_MOVE;
                MotionEvent event = MotionEvent.obtain(down, SystemClock.uptimeMillis(), action, x, strip[2], 0);
                event.setSource(InputDevice.SOURCE_TOUCHSCREEN);
                assertTrue(automation.injectInputEvent(event, true));
                event.recycle();
                SystemClock.sleep(16);
            }
            SystemClock.sleep(300);
        }
        fail(word + " cannot be reached: " + candidates());
    }

    private static CandidateView candidateView() throws Exception {
        return get(service(), LIMEService.class, "mCandidateView", CandidateView.class);
    }

    @SuppressWarnings("unchecked")
    private static List<Mapping> visibleCandidates() throws Exception {
        return onMain(() -> {
            CandidateView view = candidateView();
            if (view == null || !view.isShown()) return new ArrayList<>();
            List<Mapping> list = get(view, CandidateView.class, "mSuggestions", List.class);
            return list == null ? new ArrayList<>() : new ArrayList<>(list);
        });
    }

    /** The line above the candidates that shows the typed keys as symbols. */
    private static String readingLine() throws Exception {
        return onMain(() -> {
            TextView line = get(candidateView(), CandidateView.class, "mComposingTextView", TextView.class);
            return line == null || line.getVisibility() != View.VISIBLE ? "" : line.getText().toString();
        });
    }

    /** Keeps the screen for a visual check. The gate copies the files. */
    private static void record(String action) throws Exception {
        shell(String.format(Locale.US, "screencap -p %s/%03d-%s-%s.png", CAPTURES, ++captures, mode, action));
    }

    /** Visible candidates in order, without the typed code. */
    private static List<String> candidates() throws Exception {
        List<String> words = new ArrayList<>();
        for (Mapping mapping : visibleCandidates()) {
            if (!mapping.isComposingCodeRecord()) words.add(mapping.getWord());
        }
        if (words.isEmpty()) words.add("<no candidates>");
        return words;
    }

    private static void expectFirst(String word) throws Exception {
        waitFor(word + " is first", () -> candidates().get(0).equals(word));
    }

    private static void pick(String word) throws Exception {
        assertTrue(word + " is not offered: " + candidates(), candidates().contains(word));
        reveal(word);
        int[] point = onMain(() -> {
            CandidateView view = candidateView();
            List<?> list = get(view, CandidateView.class, "mSuggestions", List.class);
            int[] x = get(view, CandidateView.class, "mWordX", int[].class);
            int[] width = get(view, CandidateView.class, "mWordWidth", int[].class);
            int[] origin = new int[2];
            view.getLocationOnScreen(origin);
            for (int i = 0; i < list.size(); i++) {
                Mapping mapping = (Mapping) list.get(i);
                if (mapping.isComposingCodeRecord() || !word.equals(mapping.getWord())) continue;
                int center = x[i] + width[i] / 2 - view.getScrollX();
                assertTrue(word + " is off screen", width[i] > 0 && center < view.getWidth());
                return new int[]{origin[0] + center, origin[1] + view.getHeight() / 2};
            }
            throw new AssertionError(word);
        });
        String before = text();
        touch(point);
        waitFor("pick " + word + " after " + before, () -> {
            String now = text();
            return now != null && !now.equals(before) && now.contains(word);
        });
        settle();
        record("pick-" + word);
    }

    private static void touch(int[] point) {
        long now = SystemClock.uptimeMillis();
        for (int action : new int[]{MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP}) {
            MotionEvent event = MotionEvent.obtain(now, SystemClock.uptimeMillis(), action, point[0], point[1], 0);
            event.setSource(InputDevice.SOURCE_TOUCHSCREEN);
            assertTrue("touch was not delivered", automation.injectInputEvent(event, true));
            event.recycle();
            if (action == MotionEvent.ACTION_DOWN) SystemClock.sleep(60);
        }
    }

    /** Waits until the candidate query for the current text has reached the strip. */
    private static void settle() throws Exception {
        instrumentation.waitForIdleSync();
        List<String> previous = null;
        long end = SystemClock.uptimeMillis() + 5000;
        int stable = 0;
        while (SystemClock.uptimeMillis() < end && stable < 4) {
            List<String> now = candidates();
            stable = now.equals(previous) ? stable + 1 : 0;
            previous = now;
            SystemClock.sleep(100);
        }
    }

    private static AccessibilityNodeInfo field() {
        AccessibilityNodeInfo root = automation.getRootInActiveWindow();
        return root == null ? null : find(root);
    }

    private static String text() {
        AccessibilityNodeInfo field = field();
        if (field == null) return null;
        CharSequence text = field.getText();
        return text == null || field.isShowingHintText() ? "" : text.toString();
    }

    private static AccessibilityNodeInfo find(AccessibilityNodeInfo node) {
        if (node.isEditable()) return node;
        for (int i = 0; i < node.getChildCount(); i++) {
            AccessibilityNodeInfo child = node.getChild(i);
            AccessibilityNodeInfo found = child == null ? null : find(child);
            if (found != null) return found;
        }
        return null;
    }

    private static void endInput() throws Exception {
        shell("input keyevent KEYCODE_HOME");
        waitFor("end of input", () -> {
            // With LIME open the keyboard is hidden already. A late Home key would then cover the next client.
            AccessibilityNodeInfo root = automation.getRootInActiveWindow();
            if (root == null || String.valueOf(root.getPackageName()).startsWith("org.limeime")) return false;
            LIMEService service = service();
            return service == null || !service.isInputViewShown();
        });
    }

    // Database

    /** Another table with a few rows as the active one. reset() and restoreDevice() clean up. */
    private static void otherTable(String name, String keyboard, String... rows) {
        table = name;
        mode = name;
        assertTrue(PreferenceManager.getDefaultSharedPreferences(context).edit().putString("keyboard_list", name)
                .putBoolean("smart_chinese_input", false).commit());
        db.execSQL("DROP TABLE IF EXISTS ldqp_other");
        db.execSQL("CREATE TABLE ldqp_other AS SELECT * FROM " + name);
        db.execSQL("DELETE FROM " + name);
        db.execSQL("DELETE FROM im WHERE code='" + name + "'");
        db.execSQL("INSERT INTO im(code,title,desc) VALUES('" + name + "','name','" + name + "')");
        db.execSQL("INSERT INTO im(code,title,desc,keyboard) VALUES('" + name + "','keyboard','" + name + "','" + keyboard + "')");
        for (int i = 0; i < rows.length; i += 2) {
            db.execSQL("INSERT INTO " + name + "(code,word,score,basescore) VALUES(?,?,0,1000)", new Object[]{rows[i], rows[i + 1]});
        }
    }

    private static void restoreOtherTable() {
        if (table == null || table.equals("phonetic")) return;
        db.execSQL("DELETE FROM " + table);
        db.execSQL("INSERT INTO " + table + " SELECT * FROM ldqp_other");
        db.execSQL("DROP TABLE ldqp_other");
        db.execSQL("DELETE FROM im WHERE code='" + table + "'");
        table = "phonetic";
    }

    /** Like the download in Settings: the import of the app replaces the table. */
    private static void importDictionary() throws Exception {
        importDictionary("phoneticcomplete.zip", 90000);
    }

    private static void importDictionary(String name, int rows) throws Exception {
        importDictionary(name, "phonetic", rows);
    }

    private static void importDictionary(String name, String target, int rows) throws Exception {
        File zip = new File(context.getCacheDir(), name);
        try (InputStream in = instrumentation.getContext().getAssets().open(zip.getName());
             FileOutputStream out = new FileOutputStream(zip)) {
            byte[] buffer = new byte[65536];
            for (int n; (n = in.read(buffer)) > 0; ) out.write(buffer, 0, n);
        }
        DBServer.getInstance(context).importZippedDb(zip, target);
        assertTrue(zip.delete());
        try (Cursor cursor = db.rawQuery("SELECT count(*) FROM " + target, null)) {
            assertTrue(cursor.moveToFirst() && cursor.getInt(0) > rows);
        }
    }

    /** The phrases that the user used, as word/uses. This is what LIME learned, with a row in the table or without one. */
    private static void expectPhrases(String... expected) throws Exception {
        long end = SystemClock.uptimeMillis() + 5000;
        while (!phrases().equals(Arrays.asList(expected)) && SystemClock.uptimeMillis() < end) SystemClock.sleep(50);
        SystemClock.sleep(800);
        assertEquals(Arrays.asList(expected), phrases());
    }

    private static List<String> phrases() {
        List<String> phrases = new ArrayList<>();
        try (Cursor cursor = db.rawQuery("SELECT word, userscore FROM ngram WHERE context='' AND userscore>0 AND length(word)>1"
                + " ORDER BY word", null)) {
            while (cursor.moveToNext()) phrases.add(cursor.getString(0) + "/" + cursor.getInt(1));
        }
        return phrases;
    }

    private static void forgetUses() {
        db.execSQL("DELETE FROM ngram WHERE basescore IS NULL AND (userscore>0 OR customorder IS NOT NULL)");
        db.execSQL("UPDATE ngram SET userscore=0, customorder=NULL WHERE userscore>0 OR customorder IS NOT NULL");
    }

    /** The user used {@code second} after {@code first} so often. */
    private static void usePair(String first, String second, int uses) {
        db.execSQL("INSERT INTO ngram(context,word,userscore) VALUES(?,?,?) ON CONFLICT(context,word) DO UPDATE SET userscore=excluded.userscore",
                new Object[]{first, second, uses});
    }

    /** How often the user picked a row, as SQL. A row that LIME made has 1 as its score. */
    private static String uses(String table) {
        return "max(ifnull(score,0), ifnull((SELECT n.userscore FROM ngram AS n WHERE n.context='@#" + table + "/'||" + table
                + ".code AND n.word=" + table + ".word),0))";
    }

    private static void reset(String[][] learned) {
        db.beginTransaction();
        try {
            db.delete("phonetic", null, null);
            db.delete("related", null, null);
            forgetUses();
            for (Object[] row : DICTIONARY) {
                String code = (String) row[0];
                String plain = code.charAt(0) + code.substring(1).replaceAll("[3467 ]", "");
                db.execSQL("INSERT INTO phonetic(code,code3r,word,score,basescore) VALUES(?,?,?,0,?)",
                        new Object[]{code, plain, row[1], row[2]});
            }
            for (String[] row : learned) {
                db.execSQL("INSERT INTO phonetic(code,code3r,word,score) VALUES(?,?,?,1)",
                        new Object[]{row[0], row[0], row[1]});
            }
            db.setTransactionSuccessful();
        } finally {
            db.endTransaction();
        }
    }

    /** Learned phrases as code/word/score. Runtime learning also records its first character. */
    private static List<String> learned() {
        return phrases();
    }

    private static void expectLearned(String... expected) throws Exception {
        long end = SystemClock.uptimeMillis() + 5000;
        while (!learned().equals(Arrays.asList(expected)) && SystemClock.uptimeMillis() < end) SystemClock.sleep(50);
        SystemClock.sleep(800);
        assertEquals(Arrays.asList(expected), learned());
    }

    private static void expectTableLearned(String... expected) throws Exception {
        List<String> rows = new ArrayList<>();
        try (Cursor cursor = db.rawQuery("SELECT code, word, " + uses("phonetic") + " FROM phonetic WHERE length(word) > 1"
                + " ORDER BY code, word", null)) {
            while (cursor.moveToNext()) rows.add(cursor.getString(0) + "/" + cursor.getString(1) + "/" + cursor.getInt(2));
        }
        assertEquals(Arrays.asList(expected), rows);
    }

    private static void waitForScore(String code, String word, int expected) throws Exception {
        waitFor(code + "/" + word + " score " + expected, () -> {
            try (Cursor cursor = db.rawQuery("SELECT " + uses("phonetic") + " FROM phonetic WHERE code=? AND word=?",
                    new String[]{code, word})) {
                return cursor.moveToFirst() && cursor.getInt(0) == expected;
            }
        });
    }

    private static void waitFor(String what, Callable<Boolean> condition) throws Exception {
        long end = SystemClock.uptimeMillis() + 10000;
        while (SystemClock.uptimeMillis() < end) {
            if (condition.call()) return;
            SystemClock.sleep(50);
        }
        fail("timed out: " + what + ", text=" + text() + ", candidates="
                + (service() == null ? "no service" : candidates()));
    }

    private static String shell(String command) throws Exception {
        ParcelFileDescriptor output = automation.executeShellCommand(command);
        try (InputStream in = new ParcelFileDescriptor.AutoCloseInputStream(output)) {
            ByteArrayOutputStream bytes = new ByteArrayOutputStream();
            byte[] buffer = new byte[4096];
            for (int n; (n = in.read(buffer)) > 0; ) bytes.write(buffer, 0, n);
            return bytes.toString("UTF-8");
        }
    }
}

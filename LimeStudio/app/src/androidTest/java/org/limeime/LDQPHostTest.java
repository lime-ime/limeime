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
import android.app.Instrumentation;
import android.app.UiAutomation;
import android.content.Context;
import android.content.SharedPreferences;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import android.graphics.Bitmap;
import android.graphics.Rect;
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

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.lang.reflect.Field;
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
        shell("input keyevent KEYCODE_HOME");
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
        expectLearned("sc/你好/1", "sucl/你好/1");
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
        assertEquals(list.toString(), "好", list.get(0));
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
        expectLearned("sc/女孩/1", "smc9/女孩/1");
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
            expectLearned("sc/你好/" + round, "sucl/你好/" + round);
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
        // Path 3 QP rows are deferred, so sc/你好 is intentionally absent.
        expectCodes("sucl");
        for (boolean smart : new boolean[]{true, false}) {
            configure("phonetic", smart);
            for (String spelling : new String[]{"su3cl3", "sucl"}) {
                startSession();
                type(spelling);
                assertEquals(spelling + " smart=" + smart, "你好", candidates().get(0));
                // The learned row has no tones. The line still shows what was typed.
                assertEquals(spelling + " smart=" + smart,
                        spelling.equals("sucl") ? "ㄋㄧㄏㄠ" : "ㄋㄧˇㄏㄠˇ", readingLine());
            }
        }
        expectCodes("sucl");
    }

    /** Bug 13 control: a repeated input still learns its phrase. */
    @Test(timeout = 60000)
    public void repeatedInputStillLearns() throws Exception {
        startSession();
        type("sucl");
        assertEquals("你好", candidates().get(0));
        backspace(4);
        assertEquals("", text());
        type("sucl");
        pick("你好");
        endInput();
        expectCodes("sucl");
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
        expectLearned("uj/一五/1");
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
        pick("你好");
        endInput();
        expectCodes("sucl");
        startSession();
        type("ne3hz3");
        assertEquals("ㄋㄧˇㄏㄠˇ", readingLine());
    }

    /** Bugs 8 and 14, with the agreed exception: dual layouts have no LD, so a pick takes the buffer. */
    @Test(timeout = 90000)
    public void hsuReadsTonesAndHasNoLD() throws Exception { dualLayout("hsu", "nefhwf", "nehw"); }

    @Test(timeout = 90000)
    public void eten26ReadsTonesAndHasNoLD() throws Exception { dualLayout("eten26", "nejhzj", "nehz"); }

    private void dualLayout(String layout, String toned, String plain) throws Exception {
        configure(layout, true);
        startSession();
        type(plain);
        pick("你");
        assertEquals("a dual layout pick consumes the full buffer", "你", text());
        type(toned);
        assertEquals("你好", candidates().get(0));
        pick("你好");
        assertEquals("你你好", text());
        endInput();
        expectCodes("sucl");
    }

    // Keyboard

    private static void configure(String layout, boolean smart) {
        mode = layout + (smart ? "-smart" : "-plain");
        SharedPreferences prefs = PreferenceManager.getDefaultSharedPreferences(context);
        assertTrue(prefs.edit().putString("phonetic_keyboard_type", layout).putString("keyboard_list", "phonetic")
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
        waitFor("old keyboard service", () -> service() == null);
        new SearchServer(context).initialCache();
        shell("ime enable " + IME);
        shell("ime set " + IME);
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

    private static void pick(String word) throws Exception {
        assertTrue(word + " is not offered: " + candidates(), candidates().contains(word));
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
            LIMEService service = service();
            return service == null || !service.isInputViewShown();
        });
    }

    // Database

    private static void reset(String[][] learned) {
        db.beginTransaction();
        try {
            db.delete("phonetic", null, null);
            db.delete("related", null, null);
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
        List<String> rows = new ArrayList<>();
        try (Cursor cursor = db.rawQuery("SELECT code, word, score FROM phonetic WHERE length(word) > 1"
                + " ORDER BY code, word", null)) {
            while (cursor.moveToNext()) {
                rows.add(cursor.getString(0) + "/" + cursor.getString(1) + "/" + cursor.getInt(2));
            }
        }
        return rows;
    }

    private static void expectLearned(String... expected) throws Exception {
        long end = SystemClock.uptimeMillis() + 5000;
        while (!learned().equals(Arrays.asList(expected)) && SystemClock.uptimeMillis() < end) SystemClock.sleep(50);
        SystemClock.sleep(800);
        assertEquals(Arrays.asList(expected), learned());
    }

    /** Android also adds the pick itself to the score of the new row, so only codes are exact here. */
    private static void expectCodes(String... expected) throws Exception {
        Callable<List<String>> codes = () -> {
            List<String> rows = new ArrayList<>();
            for (String row : learned()) rows.add(row.substring(0, row.indexOf('/')));
            return rows;
        };
        long end = SystemClock.uptimeMillis() + 5000;
        while (!codes.call().equals(Arrays.asList(expected)) && SystemClock.uptimeMillis() < end) SystemClock.sleep(50);
        SystemClock.sleep(800);
        assertEquals(Arrays.asList(expected), codes.call());
        assertEquals(Collections.nCopies(expected.length, "你好"), words());
    }

    private static List<String> words() {
        List<String> words = new ArrayList<>();
        for (String row : learned()) words.add(row.split("/")[1]);
        return words;
    }

    private static void waitForScore(String code, String word, int expected) throws Exception {
        waitFor(code + "/" + word + " score " + expected, () -> {
            try (Cursor cursor = db.rawQuery("SELECT score FROM phonetic WHERE code=? AND word=?",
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

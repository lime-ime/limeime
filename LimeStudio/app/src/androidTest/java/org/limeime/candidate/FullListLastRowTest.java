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

package org.limeime.candidate;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;
import static org.junit.Assume.assumeTrue;

import android.app.Instrumentation;
import android.content.Context;
import android.content.ContextWrapper;
import android.os.Build;
import android.os.SystemClock;
import android.view.Gravity;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.ScrollView;

import androidx.test.core.app.ActivityScenario;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.junit.Test;
import org.junit.runner.RunWith;
import org.limeime.LIMEService;
import org.limeime.R;
import org.limeime.data.Mapping;
import org.limeime.ui.LIMESettings;

import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.List;

/**
 * The list of all candidates covers the keyboard down to the lower edge of the display. From Android 15 this includes
 * the place of the navigation bar, so the end of the list must stop above that bar. If the bar is at the side, the list
 * must not reach under it.
 */
@RunWith(AndroidJUnit4.class)
public class FullListLastRowTest {
    private static final Instrumentation TEST = InstrumentationRegistry.getInstrumentation();

    private final LIMEService service = new LIMEService();
    private CandidateView candidates;
    private int bar;

    @Test(timeout = 60000)
    public void lastRowStopsAboveTheNavigationBar() throws Exception {
        try (ActivityScenario<LIMESettings> screen = ActivityScenario.launch(LIMESettings.class)) {
            ScrollView list = open(screen, 300);
            TEST.runOnMainSync(() -> list.scrollTo(0, 100000));
            TEST.waitForIdleSync();
            TEST.runOnMainSync(() -> {
                assertTrue("the list is longer than its place", list.getScrollY() > 0);
                assertEquals("the end of the last row", edge(list) - bar, edge(list.getChildAt(0)));
                closeList();
            });
        }
    }

    @Test(timeout = 60000)
    public void shortListDoesNotScroll() throws Exception {
        try (ActivityScenario<LIMESettings> screen = ActivityScenario.launch(LIMESettings.class)) {
            ScrollView list = open(screen, 4);
            TEST.runOnMainSync(() -> {
                assertFalse(list.canScrollVertically(1));
                closeList();
            });
        }
    }

    /** In landscape with three buttons, Android puts the window of the keyboard beside the navigation bar. */
    @Test(timeout = 60000)
    public void listIsNotWiderThanTheKeyboard() throws Exception {
        try (ActivityScenario<LIMESettings> screen = ActivityScenario.launch(LIMESettings.class)) {
            ScrollView list = open(screen, 300, 126);
            CandidateExpandedView words = (CandidateExpandedView) list.getChildAt(0);
            int rows = read(words, "mRows");
            int[] size = read(words, "mRowSize");
            int[][] x = read(words, "mWordX");
            int[][] width = read(words, "mWordWidth");
            TEST.runOnMainSync(() -> {
                int end = rightEdge((View) candidates.getParent().getParent());
                int arrow = rightEdge(list.getRootView().findViewById(R.id.candidate_expand_collapse));
                assertTrue("the arrow that closes the list ends at " + arrow + ", the keyboard at " + end, arrow <= end);
                int[] place = new int[2];
                words.getLocationOnScreen(place);
                assertTrue("the list has more than one row", rows > 1);
                for (int row = 0; row < rows; row++) {
                    int last = size[row] - 1;
                    int rowEnd = place[0] + x[row][last] + width[row][last];
                    assertTrue("row " + row + " ends at " + rowEnd + ", the keyboard at " + end, rowEnd <= end);
                }
                closeList();
            });
        }
    }

    @SuppressWarnings("unchecked")
    private static <T> T read(Object from, String name) throws Exception {
        Field field = from.getClass().getDeclaredField(name);
        field.setAccessible(true);
        return (T) field.get(from);
    }

    private static int rightEdge(View view) {
        int[] place = new int[2];
        view.getLocationOnScreen(place);
        return place[0] + view.getWidth();
    }

    private ScrollView open(ActivityScenario<LIMESettings> screen, int words) throws Exception {
        assumeTrue("Before Android 15 the keyboard ends above the bar", Build.VERSION.SDK_INT >= 35);
        ScrollView list = open(screen, words, 0);
        assertTrue("this device has a navigation bar", bar > 0);
        return list;
    }

    /** Shows the keyboard of LIME at the bottom of the display, beside a free side, and opens the list of all candidates. */
    private ScrollView open(ActivityScenario<LIMESettings> screen, int words, int side) throws Exception {
        Method attach = ContextWrapper.class.getDeclaredMethod("attachBaseContext", Context.class);
        attach.setAccessible(true);
        attach.invoke(service, TEST.getTargetContext());
        screen.onActivity(activity -> {
            service.onCreate();
            service.onInitializeInterface();
            View keyboard = service.onCreateInputView();
            bar = keyboard.getPaddingBottom();
            FrameLayout.LayoutParams place = new FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT,
                    FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM);
            place.rightMargin = side;
            activity.addContentView(keyboard, place);
            candidates = keyboard.findViewById(R.id.candidatesView);
        });
        settle();
        List<Mapping> list = new ArrayList<>();
        for (int i = 0; i < words; i++) {
            Mapping word = new Mapping();
            word.setCode("a");
            word.setWord("字");
            word.setExactMatchToCodeRecord();
            list.add(word);
        }
        TEST.runOnMainSync(() -> {
            candidates.setSuggestions(list, false);
            candidates.doUpdateCandidatePopup();
        });
        settle();
        return read(candidates, "mPopupScrollView");
    }

    private void closeList() {
        candidates.hideCandidatePopup();
    }

    private static void settle() {
        SystemClock.sleep(700);
        TEST.waitForIdleSync();
    }

    /** The lower edge on the display. */
    private static int edge(View view) {
        int[] place = new int[2];
        view.getLocationOnScreen(place);
        return place[1] + view.getHeight();
    }
}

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
import static org.junit.Assume.assumeTrue;

import android.app.Instrumentation;
import android.content.Context;
import android.content.ContextWrapper;
import android.os.Build;
import android.os.SystemClock;
import android.view.View;
import android.view.inputmethod.EditorInfo;

import androidx.core.graphics.Insets;
import androidx.core.view.ViewCompat;
import androidx.core.view.WindowInsetsCompat;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.junit.Test;
import org.junit.runner.RunWith;

import java.lang.reflect.Method;
import java.util.concurrent.Callable;
import java.util.concurrent.FutureTask;

/**
 * The keyboard has its full height in the first layout. If the candidate bar or the place of the navigation bar comes
 * later, the window grows while Android starts to show it. Android 15 then sometimes draws it lower by this height.
 */
@RunWith(AndroidJUnit4.class)
public class KeyboardFirstHeightTest {
    private static final Instrumentation TEST = InstrumentationRegistry.getInstrumentation();

    private final LIMEService service = new LIMEService();

    @Test(timeout = 60000)
    public void firstLayoutHasTheHeightOfTheCandidateBar() throws Exception {
        View[] view = new View[1];
        // One step on the main thread, as Android does it: no message of LIME can come before the first layout.
        int[] first = onMain(() -> {
            openLime();
            EditorInfo field = new EditorInfo();
            field.inputType = EditorInfo.TYPE_CLASS_TEXT;
            service.onStartInput(field, false);
            view[0] = service.onCreateInputView();
            service.onStartInputView(field, false);
            return heights(view[0]);
        });
        SystemClock.sleep(1000);
        TEST.waitForIdleSync();
        int[] later = onMain(() -> heights(view[0]));

        assertTrue("the candidate bar is shown", later[1] > 0);
        assertEquals("the candidate bar in the first layout", later[1], first[1]);
        assertEquals("the keyboard in the first layout", later[0], first[0]);
    }

    /** From Android 15, LIME itself keeps the place of the navigation bar free. The first layout needs it too. */
    @Test(timeout = 60000)
    public void firstLayoutHasThePlaceOfTheNavigationBar() throws Exception {
        assumeTrue(LIMEService.shouldForceImeEdgeToEdge(Build.VERSION.SDK_INT));
        View view = onMain(() -> {
            openLime();
            return service.onCreateInputView();
        });
        int bar = view.getPaddingBottom();
        assertTrue("this device has a navigation bar", bar > 0);
        assertEquals("a window without a height yet", bar, below(view, 0, true));
        assertEquals(bar, below(view, bar, true));
        assertEquals("a window that is not in its place yet", bar, below(view, 21, true));
        assertEquals("a hidden bar", 0, below(view, 0, false));
        assertEquals(bar, below(view, bar, true));
        assertEquals("a higher bar", bar + 50, below(view, bar + 50, true));
    }

    private void openLime() throws Exception {
        Method attach = ContextWrapper.class.getDeclaredMethod("attachBaseContext", Context.class);
        attach.setAccessible(true);
        attach.invoke(service, TEST.getTargetContext());
        service.onCreate();
        service.onInitializeInterface();
    }

    /** The free place below the keys after Android sent this height of the navigation bar. */
    private static int below(View view, int bar, boolean visible) throws Exception {
        WindowInsetsCompat insets = new WindowInsetsCompat.Builder()
                .setInsets(WindowInsetsCompat.Type.navigationBars(), Insets.of(0, 0, 0, bar))
                .setVisible(WindowInsetsCompat.Type.navigationBars(), visible)
                .build();
        return onMain(() -> {
            ViewCompat.dispatchApplyWindowInsets(view, insets);
            return view.getPaddingBottom();
        });
    }

    /** The height of the whole keyboard and of its candidate bar. */
    private static int[] heights(View view) {
        int width = view.getResources().getDisplayMetrics().widthPixels;
        view.measure(View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(view.getResources().getDisplayMetrics().heightPixels,
                        View.MeasureSpec.AT_MOST));
        view.layout(0, 0, view.getMeasuredWidth(), view.getMeasuredHeight());
        return new int[]{view.getHeight(), view.findViewById(R.id.input_candidate_strip).getHeight()};
    }

    private static <T> T onMain(Callable<T> work) throws Exception {
        FutureTask<T> task = new FutureTask<>(work);
        TEST.runOnMainSync(task);
        return task.get();
    }
}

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

import static org.junit.Assert.assertTrue;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.drawable.Drawable;
import android.view.ContextThemeWrapper;

import androidx.core.graphics.ColorUtils;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.junit.Test;
import org.junit.runner.RunWith;
import org.limeime.candidate.CandidateView;

import java.lang.reflect.Field;

/** The mark tells what Space writes, so the text on it must be readable: 4.5 to 1 as in WCAG. */
@RunWith(AndroidJUnit4.class)
public class CandidateMarkTest {
    private static final int[] THEMES = {R.style.LIMETheme_Light, R.style.LIMETheme_Dark, R.style.LIMETheme_Pink,
            R.style.LIMETheme_TechBlue, R.style.LIMETheme_FashionPurple, R.style.LIMETheme_RelaxGreen};

    @Test
    public void textOnTheMarkIsReadableInEveryTheme() throws Exception {
        for (int theme : THEMES) check(theme, 0);
    }

    /** The system can have any accent colour. Black and white are the hardest ones. */
    @Test
    public void textOnTheMarkIsReadableWithEverySystemAccent() throws Exception {
        for (int accent : new int[]{0xFF000000, 0xFFFFFFFF, 0xFFFFFF00, 0xFF0000FF, 0xFFFF0000, 0xFF00FF00, 0xFF485D92, 0xFFB1C5FF}) {
            check(R.style.LIMETheme_Light, accent);
            check(R.style.LIMETheme_Dark, accent);
        }
    }

    private static void check(int theme, int accent) throws Exception {
        InstrumentationRegistry.getInstrumentation().runOnMainSync(() -> {
            try {
                Context context = new ContextThemeWrapper(InstrumentationRegistry.getInstrumentation().getTargetContext(), theme);
                CandidateView view = new CandidateView(context, null);
                if (accent != 0) view.applyFollowSystemAccentColor(accent, theme == R.style.LIMETheme_Dark);
                Bitmap bitmap = Bitmap.createBitmap(40, 40, Bitmap.Config.ARGB_8888);
                bitmap.eraseColor((int) get(view, "mColorBackground"));
                Drawable mark = (Drawable) get(view, "mDrawableSuggestHighlight");
                mark.setBounds(0, 0, 40, 40);
                mark.draw(new Canvas(bitmap));
                for (String text : new String[]{"mColorComposingCodeHighlight", "mColorNormalTextHighlight"}) {
                    double contrast = ColorUtils.calculateContrast((int) get(view, text), bitmap.getPixel(20, 20));
                    assertTrue(context.getResources().getResourceEntryName(theme) + ", accent " + Integer.toHexString(accent)
                            + ", " + text + ": " + contrast, contrast >= 4.5);
                }
            } catch (ReflectiveOperationException e) {
                throw new AssertionError(e);
            }
        });
    }

    private static Object get(CandidateView view, String name) throws ReflectiveOperationException {
        Field field = CandidateView.class.getDeclaredField(name);
        field.setAccessible(true);
        return field.get(view);
    }
}

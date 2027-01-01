package org.limeime;

import android.content.Context;
import android.content.SharedPreferences;
import android.content.res.Configuration;
import android.text.InputType;
import android.view.ContextThemeWrapper;
import android.view.inputmethod.EditorInfo;

import androidx.preference.PreferenceManager;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.limeime.global.LIME;
import org.junit.Test;
import org.junit.runner.RunWith;

import java.lang.reflect.Field;
import java.lang.reflect.Method;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;

/**
 * #444: a new keyboard process whose first field is a short-message field must set up the Chinese input method,
 * and keep the keyboard mode of a message field.
 */
@RunWith(AndroidJUnit4.class)
public class LIMEServiceShortMessageStartTest {

    @Test
    public void shortMessageFieldSetsUpTheInputMethodInANewService() throws Exception {
        Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        SharedPreferences prefs = PreferenceManager.getDefaultSharedPreferences(context);
        String oldIm = prefs.getString("keyboard_list", null);
        String oldType = prefs.getString("phonetic_keyboard_type", null);
        // An earlier class can leave 注音 not installed. The keyboard then starts with another input method.
        SearchServer tables = new SearchServer(context);
        boolean added = tables.getImConfigList("phonetic", null).isEmpty();
        if (added) tables.setImConfig("phonetic", LIME.IM_FULL_NAME, "注音");
        prefs.edit().putString("keyboard_list", "phonetic").putString("phonetic_keyboard_type", "phonetic").commit();

        LIMEService service = new LIMEService();
        Method attach = android.content.ContextWrapper.class.getDeclaredMethod("attachBaseContext", Context.class);
        attach.setAccessible(true);
        attach.invoke(service, new ContextThemeWrapper(context.createConfigurationContext(new Configuration()),
                R.style.AppTheme));

        Throwable[] failure = new Throwable[1];
        InstrumentationRegistry.getInstrumentation().runOnMainSync(() -> {
            try {
                service.onCreate();
                service.onCreateInputView();
                SearchServer search = (SearchServer) field("SearchSrv").get(service);
                // The table name is shared by the process: start from another one.
                search.setTableName("cj", false, false);

                EditorInfo message = new EditorInfo();
                message.inputType = InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_SHORT_MESSAGE;
                Method start = LIMEService.class.getDeclaredMethod("initOnStartInput", EditorInfo.class);
                start.setAccessible(true);
                start.invoke(service, message);

                assertEquals("phonetic", search.getTablename());
                assertTrue("number keys compose", field("hasNumberMapping").getBoolean(service));
                assertTrue("symbol keys compose", field("hasSymbolMapping").getBoolean(service));
                assertEquals(LIMEKeyboardSwitcher.MODE_IM, service.mKeyboardSwitcher.getKeyboardMode());
            } catch (Throwable t) {
                failure[0] = t;
            } finally {
                service.onDestroy();
            }
        });

        SharedPreferences.Editor restore = prefs.edit();
        if (oldIm == null) restore.remove("keyboard_list"); else restore.putString("keyboard_list", oldIm);
        if (oldType == null) restore.remove("phonetic_keyboard_type"); else restore.putString("phonetic_keyboard_type", oldType);
        restore.commit();
        if (added) tables.resetImConfig("phonetic");
        if (failure[0] != null) throw new AssertionError(failure[0]);
    }

    private static Field field(String name) throws NoSuchFieldException {
        Field field = LIMEService.class.getDeclaredField(name);
        field.setAccessible(true);
        return field;
    }
}

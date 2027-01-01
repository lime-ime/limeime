package org.limeime;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;
import static org.mockito.ArgumentMatchers.anyBoolean;
import static org.mockito.ArgumentMatchers.anyInt;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

import android.content.Context;
import android.content.SharedPreferences;
import android.content.res.Configuration;
import android.view.ContextThemeWrapper;

import androidx.preference.PreferenceManager;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.limeime.data.ChineseSymbol;
import org.limeime.data.Mapping;
import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;

import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

/**
 * #253: a search begun before composing was cleared never shows its candidates, and the emptied field
 * has the Chinese punctuation also when that search has not answered.
 */
@RunWith(AndroidJUnit4.class)
public class LIMEServiceStaleCandidateTest {

    private final Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
    private final CountDownLatch searching = new CountDownLatch(1);
    private final CountDownLatch answer = new CountDownLatch(1);
    private LIMEService service;
    private boolean oldPunctuation;

    @Before
    public void startService() throws Exception {
        SharedPreferences prefs = PreferenceManager.getDefaultSharedPreferences(context);
        oldPunctuation = prefs.getBoolean("auto_chinese_symbol", false);
        prefs.edit().putBoolean("auto_chinese_symbol", true).commit();

        Mapping old = new Mapping();
        old.setCode("1");
        old.setWord("舊");
        SearchServer search = mock(SearchServer.class);
        when(search.getMappingByCode(anyString(), anyBoolean(), anyBoolean(), anyInt())).thenAnswer(call -> {
            searching.countDown();
            answer.await(20, TimeUnit.SECONDS);
            return Collections.singletonList(old);
        });

        service = new LIMEService();
        Method attach = android.content.ContextWrapper.class.getDeclaredMethod("attachBaseContext", Context.class);
        attach.setAccessible(true);
        attach.invoke(service, new ContextThemeWrapper(context.createConfigurationContext(new Configuration()),
                R.style.AppTheme));
        onMain(() -> {
            service.onCreate();
            service.onCreateInputView();
            field("SearchSrv").set(service, search);
            field("mEnglishOnly").set(service, false);
        });
    }

    @After
    public void stopService() throws Exception {
        answer.countDown();
        onMain(() -> service.onDestroy());
        PreferenceManager.getDefaultSharedPreferences(context).edit()
                .putBoolean("auto_chinese_symbol", oldPunctuation).commit();
    }

    @Test
    public void lateSearchDoesNotReplaceThePunctuation() throws Exception {
        typeOneKey();
        onMain(() -> service.dismissCandidateComposing()); // the X of the candidate bar
        answer.countDown();
        Thread worker = (Thread) field("queryThread").get(null);
        worker.join(5_000);
        InstrumentationRegistry.getInstrumentation().waitForIdleSync();
        assertPunctuationShown();
    }

    @Test
    public void unansweredSearchStillLeavesThePunctuation() throws Exception {
        typeOneKey();
        onMain(() -> {
            Method backspace = LIMEService.class.getDeclaredMethod("handleBackspace");
            backspace.setAccessible(true);
            backspace.invoke(service);
        });
        assertPunctuationShown();
    }

    private void typeOneKey() throws Exception {
        onMain(() -> {
            ((StringBuilder) field("mComposing").get(service)).append('1');
            service.updateCandidates(false);
        });
        assertTrue(searching.await(5, TimeUnit.SECONDS));
    }

    private void assertPunctuationShown() throws Exception {
        onMain(() -> {
            List<?> shown = (List<?>) field("mCandidateList").get(service);
            assertTrue("a candidate list is shown", !shown.isEmpty());
            assertEquals(ChineseSymbol.getChineseSymoblList().get(0).getWord(), ((Mapping) shown.get(0)).getWord());
        });
    }

    private interface Step {
        void run() throws Exception;
    }

    private static void onMain(Step step) {
        Throwable[] failure = new Throwable[1];
        InstrumentationRegistry.getInstrumentation().runOnMainSync(() -> {
            try {
                step.run();
            } catch (Throwable t) {
                failure[0] = t;
            }
        });
        if (failure[0] != null) throw new AssertionError(failure[0]);
    }

    private static Field field(String name) throws NoSuchFieldException {
        Field field = LIMEService.class.getDeclaredField(name);
        field.setAccessible(true);
        return field;
    }
}

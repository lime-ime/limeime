package org.limeime;

import static org.mockito.ArgumentMatchers.anyInt;
import static org.mockito.ArgumentMatchers.argThat;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.timeout;
import static org.mockito.Mockito.verify;

import android.content.Context;
import android.content.Intent;
import android.content.res.Configuration;
import android.view.ContextThemeWrapper;
import android.view.inputmethod.InputConnection;

import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.junit.Test;
import org.junit.runner.RunWith;

import java.lang.reflect.Method;

/** #464: the recognised text is still written after a field was left and another one got the focus. */
@RunWith(AndroidJUnit4.class)
public class LIMEServiceVoiceAfterFieldChangeTest {

    @Test
    public void voiceTextArrivesAfterLeavingAField() throws Exception {
        Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
        InputConnection field = mock(InputConnection.class);
        LIMEService service = new LIMEService() {
            @Override
            public InputConnection getCurrentInputConnection() {
                return field;
            }
        };
        Method attach = android.content.ContextWrapper.class.getDeclaredMethod("attachBaseContext", Context.class);
        attach.setAccessible(true);
        attach.invoke(service, new ContextThemeWrapper(context.createConfigurationContext(new Configuration()),
                R.style.AppTheme));
        InstrumentationRegistry.getInstrumentation().runOnMainSync(() -> {
            service.onCreate();
            service.onCreateInputView();
            service.onFinishInput();
        });
        try {
            context.sendBroadcast(new Intent(VoiceInputActivity.ACTION_VOICE_RESULT)
                    .setPackage(context.getPackageName())
                    .putExtra(VoiceInputActivity.EXTRA_RECOGNIZED_TEXT, "語音"));

            verify(field, timeout(5_000)).commitText(argThat(text -> text.toString().contains("語音")), anyInt());
        } finally {
            InstrumentationRegistry.getInstrumentation().runOnMainSync(service::onDestroy);
        }
    }
}

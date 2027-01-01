package org.limeime.ui;

import static org.junit.Assert.assertEquals;

import android.app.Activity;
import android.content.Intent;

import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.limeime.ui.view.SetupFragment;
import org.junit.Test;
import org.junit.runner.RunWith;

import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.List;

/** #461: the rating card opens LIME's Play page from a build with any application ID. */
@RunWith(AndroidJUnit4.class)
public class SetupFragmentPlayStoreTest {

    @Test
    public void ratingCardOpensPublishedListingFromAnyApplicationId() {
        List<Intent> sent = new ArrayList<>();
        InstrumentationRegistry.getInstrumentation().runOnMainSync(() -> {
            try {
                SetupFragment fragment = new SetupFragment() {
                    @Override
                    public void startActivity(Intent intent) {
                        sent.add(intent);
                    }
                };
                Field activity = SetupFragment.class.getDeclaredField("activity");
                activity.setAccessible(true);
                activity.set(fragment, new Activity() {
                    @Override
                    public String getPackageName() {
                        return "net.toload.main.hd2026";
                    }
                });
                Method open = SetupFragment.class.getDeclaredMethod("openPlayStore");
                open.setAccessible(true);
                open.invoke(fragment);
            } catch (ReflectiveOperationException e) {
                throw new AssertionError(e);
            }
        });

        assertEquals(1, sent.size());
        assertEquals("market://details?id=org.limeime", sent.get(0).getDataString());
    }
}

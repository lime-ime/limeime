package org.limeime;

import androidx.test.platform.app.InstrumentationRegistry;

import java.io.InputStream;

/** The lime.db of LIME 6 for the tests, from the test APK. A build of LIME 7 does not have it in the app. */
public final class Lime6Seed {
    private Lime6Seed() {
    }

    public static InputStream open() {
        return InstrumentationRegistry.getInstrumentation().getContext().getResources().openRawResource(org.limeime.test.R.raw.lime);
    }
}

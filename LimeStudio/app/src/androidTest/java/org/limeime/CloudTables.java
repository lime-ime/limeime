package org.limeime;

import androidx.test.platform.app.InstrumentationRegistry;

import java.io.IOException;
import java.io.InputStream;
import java.net.URL;
import java.net.URLConnection;

/** Opens a table of the download list for a test. */
final class CloudTables {
    private CloudTables() {}

    /**
     * Downloads the table. With the instrumentation argument {@code localTables=true}, the file with the same name
     * comes from the repository: a new file is on the server only after the merge. A file that the test package does
     * not have is downloaded in both cases.
     */
    static InputStream open(String url) throws IOException {
        if ("true".equals(InstrumentationRegistry.getArguments().getString("localTables"))) {
            try {
                // The build puts Database/lime7/x into the test package as lime7-x.
                return InstrumentationRegistry.getInstrumentation().getContext().getAssets()
                        .open(url.substring(url.indexOf("/Database/") + "/Database/".length()).replace('/', '-'));
            } catch (java.io.FileNotFoundException e) {
                android.util.Log.i("CloudTables", "No local file, download: " + url);
            }
        }
        URLConnection conn = new URL(url).openConnection();
        conn.setConnectTimeout(30000);
        conn.setReadTimeout(30000);
        return conn.getInputStream();
    }
}

package org.limeime.limedb;

import android.content.Context;
import android.util.Log;

import net.lingala.zip4j.ZipFile;
import net.lingala.zip4j.model.FileHeader;

import org.limeime.global.LIME;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.io.RandomAccessFile;
import java.text.SimpleDateFormat;
import java.util.Arrays;
import java.util.Date;
import java.util.Locale;

/**
 * The backups that LIME makes by itself before a restore. They are the same packages as the ones of 備份資料庫, so a restore reads
 * them. A damaged lime.db is replaced with the newest good one. The name pattern and the count are the ones of LIME for the Mac.
 */
public final class SafetyBackup {

    private static final String TAG = "SafetyBackup";
    private static final int KEPT = 3;
    private static final String PREFIX = "lime_safety_";

    private SafetyBackup() {
    }

    /** Not in the folder of the databases, so that the backup of Android does not get bigger. */
    public static File folder(Context context) {
        return new File(context.getNoBackupFilesDir(), "backups");
    }

    /** The number in the name. It only grows, so the order does not follow the clock. */
    private static int number(File file) {
        String rest = file.getName().substring(PREFIX.length());
        try {
            return Integer.parseInt(rest.substring(0, Math.max(0, rest.indexOf('_'))));
        } catch (NumberFormatException e) {
            return 0;
        }
    }

    /** The safety backups, the oldest first. */
    public static File[] list(Context context) {
        File[] files = folder(context).listFiles((folder, name) -> name.startsWith(PREFIX) && name.endsWith(".zip"));
        if (files == null) return new File[0];
        Arrays.sort(files, (first, second) -> Integer.compare(number(first), number(second)));
        return files;
    }

    public interface Writer {
        void write(File zip) throws Exception;
    }

    /** A new one. The older ones stay until {@link #trim}. */
    public static File write(Context context, Writer writer) throws Exception {
        File folder = folder(context);
        if (!folder.isDirectory() && !folder.mkdirs()) throw new IOException("cannot make " + folder);
        File[] present = list(context);
        int next = present.length == 0 ? 1 : number(present[present.length - 1]) + 1;
        File file = new File(folder, PREFIX + String.format(Locale.ROOT, "%08d_", next)
                + new SimpleDateFormat("yyyyMMdd-HHmmss-SSS", Locale.US).format(new Date()) + ".zip");
        File part = new File(file.getPath() + ".part");
        try {
            writer.write(part);
            try (RandomAccessFile written = new RandomAccessFile(part, "rw")) {
                written.getFD().sync();
            }
            if (!part.renameTo(file)) throw new IOException("cannot make " + file);
        } finally {
            LimeDatabaseFile.delete(part);
        }
        return file;
    }

    /** Keep the newest ones. */
    public static void trim(Context context) {
        File[] files = list(context);
        for (int i = 0; i < files.length - KEPT; i++) LimeDatabaseFile.delete(files[i]);
    }

    /**
     * Puts the database of the newest copy that opens and passes the check in the place of the missing {@code lime.db}.
     *
     * @return the date of that copy, or null if no copy is good
     */
    static String recover(Context context, File live, int version, LimeDatabaseFile.Upgrade upgrade) {
        File[] files = list(context);
        File copy = new File(live.getPath() + ".recover_tmp");
        for (int i = files.length - 1; i >= 0; i--) {
            try {
                LimeDatabaseFile.delete(copy);
                extractDatabase(files[i], copy);
                LimeDatabaseFile.prepareRestore(copy, version, upgrade);
                if (FirstStart.enabled) FirstStart.prepareCopy(copy, live);
                LimeDatabaseFile.replace(copy, live);
                return date(files[i]);
            } catch (IOException | RuntimeException e) {
                Log.e(TAG, "Cannot use " + files[i].getName(), e);
            } finally {
                LimeDatabaseFile.delete(copy);
            }
        }
        return null;
    }

    private static void extractDatabase(File zip, File target) throws IOException {
        try (ZipFile archive = new ZipFile(zip)) {
            for (FileHeader header : archive.getFileHeaders()) {
                String name = header.getFileName();
                if (!name.equals(LIME.DATABASE_NAME) && !name.endsWith("/" + LIME.DATABASE_NAME)) continue;
                try (InputStream input = archive.getInputStream(header); OutputStream output = new FileOutputStream(target)) {
                    LimeDatabaseFile.copy(input, output);
                }
                return;
            }
        }
        throw new IOException("no " + LIME.DATABASE_NAME + " in " + zip.getName());
    }

    /** The date in the name, for the user. */
    private static String date(File file) {
        String name = file.getName();
        int start = name.indexOf('_', PREFIX.length()) + 1;
        String stamp = name.substring(start, name.length() - ".zip".length());
        if (stamp.length() < 13) return stamp;
        return stamp.substring(0, 4) + "/" + stamp.substring(4, 6) + "/" + stamp.substring(6, 8) + " "
                + stamp.substring(9, 11) + ":" + stamp.substring(11, 13);
    }
}

package org.limeime.limedb;

import android.content.Context;
import android.database.Cursor;
import org.sqlite.database.SQLException;
import org.sqlite.database.sqlite.SQLiteDatabase;
import org.sqlite.database.sqlite.SQLiteDatabaseCorruptException;
import android.system.ErrnoException;
import android.system.Os;
import android.system.OsConstants;
import android.util.Log;

import org.limeime.R;
import org.limeime.global.LIME;

import java.io.File;
import java.io.FileDescriptor;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.io.InputStream;
import java.io.OutputStream;
import java.io.RandomAccessFile;
import java.util.Arrays;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;

/**
 * Checks a database file from outside before LIME uses it.
 *
 * <p>The file is opened alone, never attached to {@code lime.db}: Android reports a damaged attached
 * file as damage of the main database, and its default handler then deletes {@code lime.db}.
 */
final class LimeDatabaseFile {

    private static final String TAG = "LimeDatabaseFile";
    private static final String[] SIDE_FILES = {"-journal", "-wal", "-shm"};

    private LimeDatabaseFile() {
    }

    /** Opens a copy or a file of the user. It is not deleted if it is damaged, and after the close it is one complete file. */
    static SQLiteDatabase open(File file) {
        return open(file, 0);
    }

    /**
     * Opens the live {@code lime.db}. In the mode WAL, the user types while lime-core or the first start writes in the same file. Each
     * object has one connection, so a change is visible at once in its next query.
     */
    static SQLiteDatabase openLive(File file) {
        return open(file, SQLiteDatabase.WAL_WITH_ONE_CONNECTION);
    }

    /** The first connection in the mode WAL writes this into the head of the file. */
    static boolean isInWalMode(File file) throws IOException {
        try (InputStream input = new FileInputStream(file)) {
            byte[] head = new byte[19];
            return input.read(head) == head.length && head[18] == 2;
        }
    }

    private static SQLiteDatabase open(File file, int more) {
        return SQLiteDatabase.openDatabase(file.getPath(), null,
                SQLiteDatabase.OPEN_READWRITE | SQLiteDatabase.NO_LOCALIZED_COLLATORS | more,
                damaged -> Log.e(TAG, "Damaged database: " + damaged.getPath()));
    }

    /**
     * Checks that a file can be imported.
     *
     * @param tables each needs words, in {@code custom} or in a table with its own name
     * @throws LimeFileException if the file is damaged or has nothing to import
     */
    static void checkImport(File file, List<String> tables, boolean related) {
        if (file == null || !file.isFile()) {
            throw new LimeFileException(R.string.error_import_db, "no file to import");
        }
        try (SQLiteDatabase db = open(file)) {
            checkIntact(db, R.string.error_import_db);
            for (String table : tables) {
                String source = columns(db, LIME.DB_TABLE_CUSTOM).isEmpty() ? table : LIME.DB_TABLE_CUSTOM;
                checkHasRows(db, source, LIME.DB_COLUMN_CODE, LIME.DB_COLUMN_WORD);
            }
            if (related) {
                checkHasRows(db, LIME.DB_TABLE_RELATED,
                        LIME.DB_RELATED_COLUMN_PWORD, LIME.DB_RELATED_COLUMN_CWORD);
            }
        } catch (LimeFileException e) {
            throw e;
        } catch (RuntimeException e) {
            throw new LimeFileException(R.string.error_import_db, "not a usable database", e);
        }
    }

    /**
     * Checks a copy of a restored database and brings it to the present version. After this it is one
     * complete file without a journal. If it fails, nothing but the copy was touched.
     *
     * @throws LimeFileException if this is not a complete backup of LIME, or one of a newer LIME
     */
    static void prepareRestore(File copy, int version, Upgrade upgrade) {
        try (SQLiteDatabase db = open(copy)) {
            try {
                checkIntact(db, R.string.error_restore_file);
            } catch (SQLException e) {
                // An old LIME could leave a broken search table of the emoji. LIME 7 does not need it, and the rest must be intact.
                if (!LimeDB.removeEmojiFts5(db)) throw e;
                checkIntact(db, R.string.error_restore_file);
            }
            if (db.getVersion() > version) {
                throw new LimeFileException(R.string.error_restore_newer, "version " + db.getVersion());
            }
            String missing = missingInLime(db);
            if (missing != null) throw new LimeFileException(R.string.error_restore_file, missing);

            db.beginTransaction();
            try {
                renameOldRelatedColumns(db);
                if (db.getVersion() != version) {
                    upgrade.run(db, db.getVersion(), version);
                    db.setVersion(version);
                }
                db.setTransactionSuccessful();
            } finally {
                db.endTransaction();
            }
        } catch (LimeFileException e) {
            throw e;
        } catch (RuntimeException e) {
            throw new LimeFileException(R.string.error_restore_file, "not a usable database", e);
        }
        if (new File(copy.getPath() + "-wal").length() > 0) {
            throw new LimeFileException(R.string.error_restore_failed, "the copy is not complete in one file");
        }
        deleteSideFiles(copy);
    }

    interface Upgrade {
        void run(SQLiteDatabase db, int oldVersion, int newVersion);
    }

    /**
     * Before 2015 the scores had other names: score or base_score for the supplied number, and
     * user_score for the learned one.
     *
     * @return the SQL for the learned score and for the supplied number
     */
    static String[] relatedScores(Set<String> columns) {
        boolean score = columns.contains("score");
        boolean userScore = columns.contains("user_score");
        if (columns.contains("basescore")) {
            return new String[]{score ? "score" : userScore ? "user_score" : "0", "basescore"};
        }
        return new String[]{userScore ? "user_score" : score ? "score" : "0",
                columns.contains("base_score") ? "base_score" : userScore && score ? "score" : "0"};
    }

    private static void renameOldRelatedColumns(SQLiteDatabase db) {
        Set<String> columns = columns(db, LIME.DB_TABLE_RELATED);
        if (columns.contains("basescore") && columns.contains("score")) return;
        String[] scores = relatedScores(columns);
        if (!columns.contains("basescore")) db.execSQL("ALTER TABLE related ADD basescore INTEGER DEFAULT 0");
        if (!columns.contains("score")) db.execSQL("ALTER TABLE related ADD score INTEGER DEFAULT 0");
        db.execSQL("UPDATE related SET score=COALESCE(" + scores[0] + ",0), basescore=COALESCE(" + scores[1] + ",0)");
    }

    /**
     * Looks only for what every version of LIME had, so that no old database is refused. A locked database
     * throws, so it never looks like one of another app.
     *
     * @return what is missing, or null if this is a database of LIME
     */
    static String missingInLime(SQLiteDatabase db) {
        if (!hasColumns(db, LIME.DB_TABLE_RELATED, LIME.DB_RELATED_COLUMN_PWORD, LIME.DB_RELATED_COLUMN_CWORD)) {
            return "no usable table related";
        }
        if (!hasColumns(db, LIME.DB_TABLE_IM, LIME.DB_IM_COLUMN_CODE, LIME.DB_IM_COLUMN_TITLE, LIME.DB_IM_COLUMN_DESC)) {
            return "no usable table im";
        }
        if (!hasColumns(db, LIME.DB_TABLE_KEYBOARD, LIME.DB_KEYBOARD_COLUMN_CODE)) return "no usable table keyboard";
        return hasMappingTable(db) ? null : "no table of an input method";
    }

    private static boolean hasMappingTable(SQLiteDatabase db) {
        try (Cursor cursor = db.rawQuery("SELECT name FROM sqlite_master WHERE type='table'", null)) {
            while (cursor.moveToNext()) {
                Set<String> columns = columns(db, cursor.getString(0));
                if (columns.contains(LIME.DB_COLUMN_CODE) && columns.contains(LIME.DB_COLUMN_WORD)) return true;
            }
        }
        return false;
    }

    private static boolean hasColumns(SQLiteDatabase db, String table, String... names) {
        return columns(db, table).containsAll(Arrays.asList(names));
    }

    /**
     * Puts a complete file in the place of the closed {@code lime.db}. A rename replaces a file in one
     * step, so at every moment either the old or the new file is there, also if the phone dies.
     */
    static void replace(File newFile, File live) throws IOException {
        // Without this, the rename can survive a power cut and the content not.
        try (RandomAccessFile file = new RandomAccessFile(newFile, "rw")) {
            file.getFD().sync();
        }
        if (live.exists() && new File(live.getPath() + "-wal").length() > 0) {
            throw new IOException("the old database is still in use");
        }
        // Left over from the closed old file, and they must not be used for the new one.
        deleteSideFiles(live);
        if (!newFile.renameTo(live)) {
            throw new IOException("cannot replace " + live);
        }
        File folder = live.getParentFile();
        if (folder == null) return;
        try {
            FileDescriptor descriptor = Os.open(folder.getPath(), OsConstants.O_RDONLY, 0);
            try {
                Os.fsync(descriptor);
            } finally {
                Os.close(descriptor);
            }
        } catch (ErrnoException e) {
            Log.w(TAG, "Cannot sync " + folder, e); // The new file is in place already.
        }
    }

    /** Puts the default database in the place of the closed or missing {@code lime.db}. */
    static void installDefault(Context context, File live) throws IOException {
        File copy = new File(live.getPath() + ".default_tmp");
        try {
            SuppliedDatabase.copyTo(context, copy);
            if (FirstStart.enabled && live.exists()) FirstStart.prepareCopy(copy, live);
            replace(copy, live);
        } finally {
            delete(copy);
        }
    }

    /**
     * Moves a damaged {@code lime.db} away, before LIME starts with the default one. The first damaged file
     * has the words of the user, so it always stays. Of later ones, only the newest is kept. They are not in
     * the folder of the databases, so that the backup of Android does not get twice the size.
     */
    static boolean setAside(Context context, File live) {
        File damaged = new File(context.getNoBackupFilesDir(), live.getName() + ".damaged");
        if (damaged.exists()) damaged = new File(damaged.getPath() + "2");
        return move(live, damaged);
    }

    /**
     * Moves a {@code lime.db} away that is the database of another app. LIME until 6.1.38 accepted one in a
     * restore. All of them stay, and none takes the place of a damaged database of LIME.
     */
    static boolean setForeignAside(Context context, File live) {
        String path = new File(context.getNoBackupFilesDir(), live.getName() + ".foreign").getPath();
        File foreign = new File(path);
        for (int number = 2; foreign.exists(); number++) foreign = new File(path + number);
        return move(live, foreign);
    }

    private static boolean move(File live, File aside) {
        deleteSideFiles(aside);
        if (!live.renameTo(aside)) {
            Log.e(TAG, "Cannot move " + live);
            return false;
        }
        for (String suffix : SIDE_FILES) {
            File file = new File(live.getPath() + suffix);
            if (file.exists() && !file.renameTo(new File(aside.getPath() + suffix))) Log.w(TAG, "Cannot move " + file);
        }
        return true;
    }

    /** This file exists until the user has seen that LIME started with the default database. It says why. */
    static File damageNotice(Context context) {
        return new File(context.getNoBackupFilesDir(), "database_damaged_notice");
    }

    /** Comes before the file is moved, so that the user also learns it if LIME is stopped in between. */
    static void leaveDamageNotice(Context context, boolean foreign) {
        try (OutputStream output = new FileOutputStream(damageNotice(context))) {
            if (foreign) output.write('f');
        } catch (IOException e) {
            Log.e(TAG, "Cannot leave a notice about the damaged database", e);
        }
    }

    /** LIME uses a safety backup. The notice says its date. */
    static void leaveRecoveredNotice(Context context, String date) {
        try (OutputStream output = new FileOutputStream(damageNotice(context))) {
            output.write(('c' + date).getBytes(StandardCharsets.UTF_8));
        } catch (IOException e) {
            Log.e(TAG, "Cannot leave a notice about the damaged database", e);
        }
    }

    /** The message for the user, or 0 if there is none. */
    static int damageNoticeText(Context context) {
        File notice = damageNotice(context);
        if (!notice.exists()) return 0;
        String content = noticeContent(notice);
        if (content.startsWith("c")) return R.string.database_recovered_notice;
        return content.isEmpty() ? R.string.database_damaged_notice : R.string.database_foreign_notice;
    }

    /** The message with its date, or null if there is none. */
    static String damageNoticeMessage(Context context) {
        int text = damageNoticeText(context);
        if (text == 0) return null;
        if (text != R.string.database_recovered_notice) return context.getString(text);
        return context.getString(text, noticeContent(damageNotice(context)).substring(1));
    }

    private static String noticeContent(File notice) {
        try (InputStream input = new FileInputStream(notice)) {
            ByteArrayOutputStream content = new ByteArrayOutputStream();
            copy(input, content);
            return new String(content.toByteArray(), StandardCharsets.UTF_8);
        } catch (IOException e) {
            Log.w(TAG, "Cannot read " + notice, e);
            return "";
        }
    }

    static void clearDamageNotice(Context context) {
        File notice = damageNotice(context);
        if (notice.exists() && !notice.delete()) Log.w(TAG, "Cannot delete " + notice);
    }

    static void copy(InputStream input, OutputStream output) throws IOException {
        byte[] buffer = new byte[LIME.BUFFER_SIZE_64KB];
        int count;
        while ((count = input.read(buffer)) != -1) output.write(buffer, 0, count);
    }

    /** Deletes a database with its journal files. */
    static void delete(File file) {
        if (file.exists() && !file.delete()) Log.w(TAG, "Cannot delete " + file);
        deleteSideFiles(file);
    }

    static void deleteSideFiles(File database) {
        for (String suffix : SIDE_FILES) {
            File file = new File(database.getPath() + suffix);
            if (file.exists() && !file.delete()) Log.w(TAG, "Cannot delete " + file);
        }
    }

    /**
     * A change is in the journal, and the file alone is not complete. Some versions of Android keep the journal after a
     * transaction, and SQLite has then written zeros over its start.
     */
    static boolean hasFilledJournal(File file) throws IOException {
        if (new File(file.getPath() + "-wal").length() > 0) return true;
        File journal = new File(file.getPath() + "-journal");
        if (journal.length() == 0) return false;
        try (InputStream input = new FileInputStream(journal)) {
            return input.read() != 0;
        }
    }

    /** Checks a closed file alone. */
    static void checkIntact(File file, int messageId) {
        try (SQLiteDatabase db = open(file)) {
            checkIntact(db, messageId);
        } catch (SQLException e) {
            throw new LimeFileException(messageId, "not a usable database", e);
        }
    }

    private static void checkIntact(SQLiteDatabase db, int messageId) {
        boolean checked = false;
        try (Cursor cursor = db.rawQuery("PRAGMA quick_check", null)) {
            while (cursor.moveToNext()) {
                checked = true;
                String result = cursor.getString(0);
                // LIME builds the search index of the emoji again. It is no data of the user.
                if ("ok".equalsIgnoreCase(result) || result.contains("inverted index for FTS")) continue;
                throw new LimeFileException(messageId, "damaged: " + result);
            }
        }
        if (!checked) throw new LimeFileException(messageId, "cannot check the database");
    }

    private static void checkHasRows(SQLiteDatabase db, String table, String first, String second) {
        Set<String> columns = columns(db, table);
        if (!columns.contains(first) || !columns.contains(second)) {
            throw new LimeFileException(R.string.error_import_db, "no usable table " + table);
        }
        try (Cursor cursor = db.rawQuery("SELECT 1 FROM \"" + table + "\" WHERE " + first + " IS NOT NULL AND "
                + second + " IS NOT NULL LIMIT 1", null)) {
            if (!cursor.moveToFirst()) {
                throw new LimeFileException(R.string.error_import_db, "nothing to import in " + table);
            }
        }
    }

    /** The column names in lower case, or an empty set if there is no such table. */
    static Set<String> columns(SQLiteDatabase db, String table) {
        return columns(db, "main", table);
    }

    static Set<String> columns(SQLiteDatabase db, String schema, String table) {
        Set<String> columns = new HashSet<>();
        try (Cursor cursor = db.rawQuery("PRAGMA " + schema + ".table_info(\"" + table + "\")", null)) {
            // cid, name, type, ...
            while (cursor.moveToNext()) columns.add(cursor.getString(1).toLowerCase(Locale.ROOT));
        }
        return columns;
    }
}

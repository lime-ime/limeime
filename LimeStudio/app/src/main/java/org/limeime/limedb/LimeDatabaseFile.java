package org.limeime.limedb;

import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import android.util.Log;

import org.limeime.R;
import org.limeime.global.LIME;

import java.io.File;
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

    private LimeDatabaseFile() {
    }

    /** Opens a file so that Android does not delete it if it is damaged. */
    static SQLiteDatabase open(File file) {
        return SQLiteDatabase.openDatabase(file.getPath(), null,
                SQLiteDatabase.OPEN_READWRITE | SQLiteDatabase.NO_LOCALIZED_COLLATORS,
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
            checkIntact(db);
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

    private static void checkIntact(SQLiteDatabase db) {
        try (Cursor cursor = db.rawQuery("PRAGMA quick_check(1)", null)) {
            if (!cursor.moveToFirst() || !"ok".equalsIgnoreCase(cursor.getString(0))) {
                throw new LimeFileException(R.string.error_import_db, "the database is damaged");
            }
        }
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

package org.limeime.limedb;

import android.content.Context;
import android.database.Cursor;
import org.sqlite.database.sqlite.SQLiteDatabase;
import org.sqlite.database.sqlite.SQLiteStatement;
import android.os.Process;
import android.os.SystemClock;
import android.util.Log;

import org.limeime.R;
import org.limeime.global.LIME;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.List;
import java.util.concurrent.CancellationException;

/**
 * Gives an existing database the new table of related words, one time for each table that LIME releases.
 *
 * <p>The database says which table it has: {@code supplied_version} has the row {@code related}. Without it, the table
 * is the first one, from 2015. A restored old backup says that too, so it gets the update again.
 *
 * <p>The new rows go into a table beside the present one, in many short steps, so that a key press never waits for the
 * whole update. The last step replaces the table and is one transaction. If LIME is stopped before it, the present
 * table is unchanged, and the next start begins again.
 */
final class RelatedUpdate {
    /** The number of the related table in {@code R.raw.lime}. A new table there needs a new number here and there. */
    static final int VERSION = 2;

    private static final String TAG = "RelatedUpdate";
    private static final String NEW_TABLE = "related_update";
    private static final int ROWS_IN_A_STEP = 500;
    /** The user can edit the related words during the update. Then it begins again, but not forever. */
    private static final int ATTEMPTS = 3;
    /** The new rows get higher ids than any old one, also than one that the user adds during the update. */
    private static final int ID_GAP = 1_000_000;

    private static boolean running;
    private static SQLiteDatabase waiting;
    private static volatile boolean stopped;

    private final SQLiteDatabase db;
    private final Context context;
    private final int version;
    /** For tests: runs before the last step. */
    Runnable beforeReplace = () -> { };

    RelatedUpdate(SQLiteDatabase db, Context context, int version) {
        this.db = db;
        this.context = context;
        this.version = version;
    }

    /**
     * Starts the update in the background if this database needs it.
     *
     * @param afterUpdate clears what LIME keeps of the old table
     */
    static void startIfNeeded(SQLiteDatabase db, Context context, Runnable afterUpdate) {
        if (version(db) >= VERSION) return;
        synchronized (RelatedUpdate.class) {
            waiting = db;
            if (running) return;
            running = true;
        }
        new Thread(() -> {
            Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND);
            SQLiteDatabase next;
            while ((next = next()) != null) {
                try {
                    if (new RelatedUpdate(next, context, VERSION).runWithDefault()) afterUpdate.run();
                } catch (CancellationException e) {
                    Log.i(TAG, "Stopped. The next start tries again.");
                } catch (IOException | RuntimeException e) {
                    Log.w(TAG, "No new related words now. The next start tries again.", e);
                }
            }
        }, TAG).start();
    }

    private static synchronized SQLiteDatabase next() {
        SQLiteDatabase next = waiting;
        waiting = null;
        running = next != null;
        if (!running) RelatedUpdate.class.notifyAll();
        return next;
    }

    /**
     * Stops a running update and waits for its end. Everyone who closes the database must call this before: a step that
     * still writes could leave its journal beside the file that a restore puts in the place of the old one.
     */
    static synchronized void stop() {
        boolean interrupted = false;
        waiting = null;
        stopped = true;
        while (running) {
            try {
                RelatedUpdate.class.wait();
            } catch (InterruptedException e) {
                interrupted = true;
            }
        }
        stopped = false;
        if (interrupted) Thread.currentThread().interrupt();
    }

    private static void checkStopped() {
        if (stopped) throw new CancellationException();
    }

    /** The number of the supplied table that this database has. */
    static int version(SQLiteDatabase db) {
        if (LimeDatabaseFile.columns(db, "supplied_version").isEmpty()) return 1;
        try (Cursor cursor = db.rawQuery("SELECT version FROM supplied_version WHERE name='related'", null)) {
            return cursor.moveToFirst() ? cursor.getInt(0) : 1;
        }
    }

    private void setVersion() {
        setVersion(db, version);
    }

    static void setVersion(SQLiteDatabase db, int version) {
        db.execSQL("CREATE TABLE IF NOT EXISTS supplied_version (name TEXT PRIMARY KEY, version INTEGER NOT NULL)");
        db.execSQL("INSERT OR REPLACE INTO supplied_version VALUES ('related', ?)", new Object[]{version});
    }

    private boolean runWithDefault() throws IOException {
        File copy = File.createTempFile("related", ".db", context.getCacheDir());
        try {
            try (InputStream input = context.getResources().openRawResource(R.raw.lime);
                 OutputStream output = new FileOutputStream(copy)) {
                LimeDatabaseFile.copy(input, output);
            }
            return run(copy);
        } finally {
            LimeDatabaseFile.delete(copy);
        }
    }

    /**
     * @param source a database with the new table
     * @return true if the related words are new. False if nothing was to do, or if the user always edited them meanwhile.
     */
    boolean run(File source) throws IOException {
        if (version(db) >= version) return false;
        try (Cursor cursor = db.rawQuery("SELECT 1 FROM related LIMIT 1", null)) {
            if (!cursor.moveToFirst()) {
                // The user has removed all related words.
                setVersion();
                return false;
            }
        }
        try (SQLiteDatabase supplied = LimeDatabaseFile.open(source)) {
            for (int attempt = 0; attempt < ATTEMPTS; attempt++) {
                try {
                    watch();
                    fill(RelatedImport.updated(db, supplied, context));
                    beforeReplace.run();
                    checkStopped();
                    if (replace()) return true;
                } finally {
                    if (db.isOpen()) cleanUp();
                }
            }
        }
        return false;
    }

    /** Writes down each pair that changes from now on, and 0 if more than a learned score changes. */
    private void watch() {
        cleanUp();
        db.beginTransactionNonExclusive();
        try {
            db.execSQL("CREATE TEMP TABLE related_change (id INTEGER PRIMARY KEY)");
            db.execSQL("CREATE TEMP TRIGGER related_added AFTER INSERT ON main.related"
                    + " BEGIN INSERT OR IGNORE INTO related_change VALUES (new._id); END");
            db.execSQL("CREATE TEMP TRIGGER related_picked AFTER UPDATE OF score ON main.related"
                    + " BEGIN INSERT OR IGNORE INTO related_change VALUES (new._id); END");
            db.execSQL("CREATE TEMP TRIGGER related_edited AFTER UPDATE OF _id, pword, cword, basescore ON main.related"
                    + " BEGIN INSERT OR IGNORE INTO related_change VALUES (0); END");
            db.execSQL("CREATE TEMP TRIGGER related_removed AFTER DELETE ON main.related"
                    + " BEGIN INSERT OR IGNORE INTO related_change VALUES (0); END");
            db.setTransactionSuccessful();
        } finally {
            db.endTransaction();
        }
    }

    private void cleanUp() {
        for (String trigger : new String[]{"added", "picked", "edited", "removed"}) {
            db.execSQL("DROP TRIGGER IF EXISTS temp.related_" + trigger);
        }
        db.execSQL("DROP TABLE IF EXISTS temp.related_change");
        db.execSQL("DROP TABLE IF EXISTS main." + NEW_TABLE);
    }

    private void fill(List<RelatedImport.Row> rows) {
        long first = 1;
        try (Cursor cursor = db.rawQuery("SELECT MAX(_id) FROM related", null)) {
            if (cursor.moveToFirst()) first = cursor.getLong(0) + ID_GAP;
        }
        db.execSQL("CREATE TABLE " + NEW_TABLE + " (_id integer primary key autoincrement, pword, cword,"
                + " score integer default 0 not null, basescore integer default 0)");
        // The names of the indexes stay when the table gets its name, so the next update needs other ones.
        db.execSQL("CREATE INDEX related_idx_pword_" + version + " ON " + NEW_TABLE + " (pword)");
        db.execSQL("CREATE INDEX related_idx_cword_" + version + " ON " + NEW_TABLE + " (cword)");
        try (SQLiteStatement insert = db.compileStatement(
                "INSERT INTO " + NEW_TABLE + " (_id, pword, cword, score, basescore) VALUES (?, ?, ?, ?, ?)")) {
            for (int start = 0; start < rows.size(); start += ROWS_IN_A_STEP) {
                checkStopped();
                int end = Math.min(start + ROWS_IN_A_STEP, rows.size());
                db.beginTransactionNonExclusive();
                try {
                    for (int i = start; i < end; i++) {
                        RelatedImport.Row row = rows.get(i);
                        insert.clearBindings();
                        insert.bindLong(1, first + i);
                        if (row.first != null) insert.bindString(2, row.first);
                        if (row.second != null) insert.bindString(3, row.second);
                        insert.bindLong(4, row.learned);
                        insert.bindLong(5, row.number);
                        insert.executeInsert();
                    }
                    db.setTransactionSuccessful();
                } finally {
                    db.endTransaction();
                }
                // The keyboard has its turn.
                SystemClock.sleep(2);
            }
        }
    }

    /** @return false if the user edited the related words meanwhile. Then nothing has changed. */
    private boolean replace() {
        int priority = Process.getThreadPriority(Process.myTid());
        // The keyboard waits for this step, so it must not run behind the other apps.
        Process.setThreadPriority(Process.THREAD_PRIORITY_DEFAULT);
        db.beginTransactionNonExclusive();
        try {
            try (Cursor cursor = db.rawQuery("SELECT 1 FROM related_change WHERE id = 0", null)) {
                if (cursor.moveToFirst()) return false;
            }
            try (Cursor cursor = db.rawQuery("SELECT pword, cword, score, basescore FROM related"
                    + " WHERE _id IN (SELECT id FROM related_change) ORDER BY _id", null)) {
                while (cursor.moveToNext()) addPicked(cursor);
            }
            db.execSQL("DROP TABLE related");
            db.execSQL("ALTER TABLE " + NEW_TABLE + " RENAME TO " + LIME.DB_TABLE_RELATED);
            RelatedList.empty(db);
            setVersion();
            db.setTransactionSuccessful();
            return true;
        } finally {
            db.endTransaction();
            Process.setThreadPriority(priority);
        }
    }

    /** A pair that the user picked or added during the update. */
    private void addPicked(Cursor pair) {
        Object[] values = {pair.getString(0), pair.getString(1), pair.getInt(2), pair.getInt(3)};
        db.execSQL("UPDATE " + NEW_TABLE + " SET score = ?3 WHERE pword IS ?1 AND cword IS ?2",
                new Object[]{values[0], values[1], values[2]});
        db.execSQL("INSERT INTO " + NEW_TABLE + " (pword, cword, score, basescore) SELECT ?1, ?2, ?3, ?4"
                + " WHERE NOT EXISTS (SELECT 1 FROM " + NEW_TABLE + " WHERE pword IS ?1 AND cword IS ?2)", values);
    }
}

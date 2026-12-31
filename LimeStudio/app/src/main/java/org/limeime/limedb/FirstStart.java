/*
 *
 *  *
 *  **    Copyright 2026, The LimeIME Open Source Project
 *  **
 *  **    Project Url: http://github.com/lime-ime/limeime/
 *  **
 *  **    This program is free software: you can redistribute it and/or modify
 *  **    it under the terms of the GNU General Public License as published by
 *  **    the Free Software Foundation, either version 3 of the License, or
 *  **    (at your option) any later version.
 *  *
 *  **    This program is distributed in the hope that it will be useful,
 *  **    but WITHOUT ANY WARRANTY; without even the implied warranty of
 *  **    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 *  **    GNU General Public License for more details.
 *  *
 *  **    You should have received a copy of the GNU General Public License
 *  **    along with this program.  If not, see <http://www.gnu.org/licenses/>.
 *  *
 *
 */

package org.limeime.limedb;

import android.content.Context;
import android.database.Cursor;
import android.os.SystemClock;
import android.util.Log;

import androidx.annotation.VisibleForTesting;
import androidx.annotation.WorkerThread;

import org.limeime.BuildConfig;
import org.limeime.core.LimeCore;
import org.sqlite.database.SQLException;
import org.sqlite.database.sqlite.SQLiteDatabase;
import org.sqlite.database.sqlite.SQLiteStatement;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.CancellationException;
import java.util.function.BooleanSupplier;

/**
 * Brings {@code lime.db} to the present language model: after an update of LIME, a restore, an import, or for a database of LIME 6. It has
 * these steps: right toneless codes, the learned words of the tables in {@code ngram}, the supplied rows of {@code ngram}, and no supplied
 * pairs in {@code related}, because the model has the next words. FirstStart.swift is the same for iOS. See LIME7.md.
 * <p>
 * All of it works in the live file, in short transactions. The first two steps are quick. After them, lime-core searches in the tables and in
 * the learned words, and the model comes while the user types. Each step can stop at any time,
 * and the next start does the rest. The user loses nothing: no step changes what the user learned, added, edited or removed.
 * <p>
 * FirstStartTask starts it, also after each restore and import. {@link LimeDB#runFirstStart} is the entry of the app.
 */
@WorkerThread
public final class FirstStart {
    /** The switch of LIME 7. It is on only in a build with the language model, and the tests change it. */
    @VisibleForTesting
    public static volatile boolean enabled = BuildConfig.LIME7;

    private static final String TAG = "FirstStart";
    /** In the table {@code metadata} of lime-core: the number of the model after a complete run. A new installation does not have it. */
    private static final String MARK = "lime_first_start";
    /** The end of the mark after the quick steps. The number before it is still 0. */
    private static final String TABLES_READY = " tables";
    private static final String TONELESS = "replace(replace(replace(replace(replace(code,'3',''),'4',''),'6',''),'7',''),' ','')";
    private static final int ATTEMPTS = 3;
    /** So a pick of the user waits only a moment. */
    private static final int ROWS_AT_ONCE = 500, IDS_AT_ONCE = 5000;
    private static final int SHORTEST_PAUSE = 15;
    /** Its age is the time since lime-core refused the database. */
    private static final String FAILED = "first_start.failed";
    private static final long PAUSE = 24 * 60 * 60 * 1000L;

    /** The tests stop the work at these places. */
    @VisibleForTesting
    public interface Steps {
        void after(String step);
    }

    private FirstStart() {
    }

    /** lime-core can search in the tables: the toneless codes are right, and {@code ngram} is there, maybe still without the model. */
    public static boolean canSearch(SQLiteDatabase db) {
        try (Cursor tables = db.rawQuery("SELECT count(*) FROM sqlite_master WHERE type='table' AND name IN ('metadata','ngram')", null)) {
            if (!tables.moveToFirst() || tables.getInt(0) < 2) return false;
        }
        try (Cursor ready = db.rawQuery("SELECT 1 FROM metadata WHERE key='" + MARK + "' AND (value LIKE '%" + TABLES_READY
                + "' OR CAST(value AS INTEGER)>0)", null)) {
            return ready.moveToFirst();
        }
    }

    /** {@link #run} is not complete. The search can be possible already, see {@link #canSearch}. */
    public static boolean isNeeded(SQLiteDatabase db) {
        try (Cursor tables = db.rawQuery("SELECT count(*) FROM sqlite_master WHERE type='table' AND name IN ('metadata','ngram')", null)) {
            if (!tables.moveToFirst() || tables.getInt(0) < 2) return true;
        }
        // A backup of LIME 7 can have the mark, but not the rows of the model and not their number.
        try (Cursor done = db.rawQuery("SELECT count(*) FROM metadata WHERE key IN ('" + MARK + "','ngram_data') AND CAST(value AS INTEGER)>="
                + SuppliedDatabase.modelVersion(), null)) {
            return !done.moveToFirst() || done.getInt(0) < 2;
        }
    }

    /**
     * The supplied lime.db has newer English words than this database, or this database has none. lime-core brings them with the model, also
     * if the model is there already. The conditions are the ones of lime-core.
     */
    public static boolean needsWords(SQLiteDatabase db) {
        int supplied = SuppliedDatabase.wordsNumber();
        if (supplied < 1) return false;
        if (LimeDatabaseFile.columns(db, "metadata").isEmpty() || !LimeDatabaseFile.columns(db, "dictionary").contains("score")) return true;
        try (Cursor done = db.rawQuery("SELECT 1 FROM metadata WHERE key='words_data' AND CAST(value AS INTEGER)>=" + supplied
                + " AND EXISTS(SELECT 1 FROM dictionary)", null)) {
            return !done.moveToFirst();
        }
    }

    /** Call it in the transaction of an import. Its toneless codes can be wrong, and it can have learned words. */
    static void runAgain(SQLiteDatabase db) {
        endPause(new File(db.getPath()));
        if (!LimeDatabaseFile.columns(db, "metadata").isEmpty()) db.execSQL("DELETE FROM metadata WHERE key='" + MARK + "'");
    }

    /**
     * For a copy that takes the place of the live database, before it does so. A backup has no supplied rows of the model, so all of the
     * work must run again.
     *
     * @param copy closed
     */
    static void prepareCopy(File copy, File live) throws IOException {
        boolean hasLearning;
        try (SQLiteDatabase db = LimeDatabaseFile.open(copy)) {
            hasLearning = !LimeDatabaseFile.columns(db, "ngram").isEmpty();
            db.beginTransaction();
            try {
                runAgain(db);
                db.setTransactionSuccessful();
            } finally {
                db.endTransaction();
            }
        } catch (SQLException e) {
            throw new IOException("cannot prepare the new database", e);
        }
        LimeDatabaseFile.deleteSideFiles(copy);
        if (!hasLearning) return; // LimeDB forgets the phrases that still wait.
        LimeCore.Result result = LimeCore.restored(copy, live);
        // The present file can be the damaged one that the restore replaces.
        if (result.code != LimeCore.OK) Log.w(TAG, "The new database does not know the old one: " + result);
    }

    /**
     * An error of lime-core can come again with each try. So LIME itself tries it only once in a day, or after an import or a restore.
     * Until then the present search works, and what the user learns is in the tables.
     */
    public static boolean isPaused(File live) {
        long age = System.currentTimeMillis() - failed(live).lastModified(); // of 0 if there is no such file
        return age >= 0 && age < PAUSE;
    }

    /** Other data are there, so the reason of the last error can be gone. */
    static void endPause(File live) {
        LimeDatabaseFile.delete(failed(live));
    }

    /** A full phone, too little memory, a busy database or a file that cannot be opened now are no fault of the data. */
    @VisibleForTesting
    public static boolean canGoAway(int code, int sqlite) {
        int kind = sqlite & 0xFF;
        return code == LimeCore.DISK_FULL || code == LimeCore.IO || code == LimeCore.READ_ONLY || code == LimeCore.BUSY
                || code == LimeCore.DATABASE_BUSY || code == LimeCore.CANCELLED
                || code == LimeCore.SQLITE && (kind == 5 || kind == 6 || kind == 7 || kind == 10 || kind == 14);
    }

    private static File failed(File live) {
        return new File(live.getParentFile(), FAILED);
    }

    /**
     * Call it if {@link #isNeeded} says so, while nobody can replace the file. After it, clear the caches of the search.
     *
     * @param isStopped any thread can stop the work with it. The next start does the rest.
     * @return false if it was stopped, or if an import came each time. Try again later, at the latest with the next start.
     * @throws IOException if it is not possible now. The database is complete, and the present search stays.
     */
    static boolean run(Context context, File live, BooleanSupplier isStopped) throws IOException {
        return run(context, live, SuppliedDatabase.file(context), isStopped, step -> { });
    }

    @VisibleForTesting
    public static boolean run(Context context, File live, File supplied, BooleanSupplier isStopped, Steps steps) throws IOException {
        try (SQLiteDatabase db = LimeDatabaseFile.openLive(live)) {
            if (!isNeeded(db) && needsWords(db)) { // Else the model brings the words.
                LimeCore.Progress goesOn = (phase, done, total) -> !isStopped.getAsBoolean();
                log(LimeCore.renewModel(live, supplied, goesOn).orThrow());
                endPause(live);
                return true;
            }
            for (int i = 0; i < ATTEMPTS; i++) {
                if (!attempt(context, db, live, supplied, isStopped, steps)) continue;
                endPause(live);
                return true;
            }
            return false;
        } catch (CancellationException e) {
            return false;
        } catch (SQLException e) {
            throw new IOException("the first start is not possible now", e);
        } catch (LimeCore.Failure e) {
            if (isStopped.getAsBoolean()) return false;
            if (canGoAway(e.result.code, e.result.sqlite)) throw e;
            try (OutputStream output = new FileOutputStream(failed(live))) {
                output.write(1); // This sets the time also if the file exists.
            } catch (IOException noFile) {
                e.addSuppressed(noFile);
            }
            throw e;
        }
    }

    private static boolean attempt(Context context, SQLiteDatabase db, File live, File supplied, BooleanSupplier isStopped, Steps steps)
            throws IOException {
        LimeCore.Progress goesOn = (phase, done, total) -> !isStopped.getAsBoolean();
        check(isStopped);
        // An import deletes it, and then all of the work must run again.
        // After a stop or an update of LIME, the search goes on during the work.
        boolean isReady = canSearch(db);
        String turn = "0 " + UUID.randomUUID() + (isReady ? TABLES_READY : "");
        db.beginTransactionNonExclusive();
        try {
            // The same table as in lime-core. A database of LIME 6 does not have it.
            db.execSQL("CREATE TABLE IF NOT EXISTS metadata(key TEXT PRIMARY KEY, value TEXT)");
            db.execSQL("INSERT OR REPLACE INTO metadata(key,value) VALUES(?,?)", new Object[]{MARK, turn});
            db.setTransactionSuccessful();
        } finally {
            db.endTransaction();
        }
        writeTonelessCodes(db, isStopped);
        steps.after("code3r");
        check(isStopped);
        // It makes ngram if the database does not have it.
        log(LimeCore.updateLearning(live, goesOn).orThrow());
        if (!isReady) {
            if (!setMark(db, turn, turn + TABLES_READY)) return false;
            turn += TABLES_READY;
            // LIME can have learned into the tables until this mark. Only larger scores and new pairs count, so nothing counts two times.
            log(LimeCore.updateLearning(live, goesOn).orThrow());
        }
        steps.after("learning");
        check(isStopped);
        log(LimeCore.renewModel(live, supplied, goesOn).orThrow());
        steps.after("model");
        removeSuppliedPairs(context, db, isStopped);
        steps.after("related");
        // A stopped update of the related words in LIME 6 leaves its helper table.
        write(db, isStopped, () -> db.execSQL("DROP TABLE IF EXISTS related_update"));
        return setMark(db, turn, String.valueOf(SuppliedDatabase.modelVersion()), "DROP TABLE IF EXISTS supplied_version");
    }

    /**
     * @param last  the present mark
     * @param after SQL for the same transaction. The table {@code supplied_version} of LIME 6 says which related words it supplied. It has no
     *              use after the first start, and a new installation does not have it. It stays until then, also after a stop.
     * @return false if an import came
     */
    private static boolean setMark(SQLiteDatabase db, String last, String next, String... after) {
        db.beginTransactionNonExclusive();
        try (SQLiteStatement mark = db.compileStatement("UPDATE metadata SET value=? WHERE key=? AND value=?")) {
            mark.bindString(1, next);
            mark.bindString(2, MARK);
            mark.bindString(3, last);
            boolean done = mark.executeUpdateDelete() > 0;
            if (done) for (String sql : after) db.execSQL(sql);
            db.setTransactionSuccessful();
            return done;
        } finally {
            db.endTransaction();
        }
    }

    private static void check(BooleanSupplier isStopped) {
        if (isStopped.getAsBoolean()) throw new CancellationException();
    }

    /** One short transaction. In the pause after it, a pick of the user finds the database free. */
    private static void write(SQLiteDatabase db, BooleanSupplier isStopped, Runnable work) {
        check(isStopped);
        long start = SystemClock.uptimeMillis();
        db.beginTransactionNonExclusive();
        try {
            work.run();
            db.setTransactionSuccessful();
        } finally {
            db.endTransaction();
        }
        SystemClock.sleep(Math.max(2 * (SystemClock.uptimeMillis() - start), SHORTEST_PAUSE)); // As in lime_model_renew
    }

    private static void writeTonelessCodes(SQLiteDatabase db, BooleanSupplier isStopped) {
        if (!LimeDatabaseFile.columns(db, "phonetic").contains("code3r")) return; // A very old backup
        String wrong = " WHERE word IS NOT NULL AND code3r IS NOT " + TONELESS;
        while (true) {
            long first;
            try (Cursor row = db.rawQuery("SELECT min(_id) FROM phonetic" + wrong, null)) {
                if (!row.moveToFirst() || row.isNull(0)) return;
                first = row.getLong(0);
            }
            write(db, isStopped, () -> db.execSQL("UPDATE phonetic SET code3r=" + TONELESS + wrong + " AND _id>=? AND _id<?",
                    new Object[]{first, first + IDS_AT_ONCE}));
        }
    }

    /** The pairs that LIME supplied and the user never picked. All others belong to the user and stay, also in {@code ngram}. */
    private static void removeSuppliedPairs(Context context, SQLiteDatabase db, BooleanSupplier isStopped) {
        if (LimeDatabaseFile.columns(db, "related").isEmpty()) return;
        List<Long> supplied = new ArrayList<>();
        try (Cursor row = db.rawQuery("SELECT _id,ifnull(pword,''),ifnull(cword,''),ifnull(basescore,0) FROM related WHERE ifnull(score,0)<=0", null)) {
            while (row.moveToNext()) {
                if (NextWords.Supplied.has(context, row.getString(1), row.getString(2), row.getInt(3))) supplied.add(row.getLong(0));
            }
        }
        for (int start = 0; start < supplied.size(); start += ROWS_AT_ONCE) {
            List<Long> part = supplied.subList(start, Math.min(start + ROWS_AT_ONCE, supplied.size()));
            write(db, isStopped, () -> {
                try (SQLiteStatement delete = db.compileStatement("DELETE FROM related WHERE _id=? AND ifnull(score,0)<=0")) {
                    for (long id : part) {
                        delete.bindLong(1, id);
                        delete.executeUpdateDelete();
                    }
                }
            });
        }
    }

    /** The lines have names of tables and numbers, and no word of the user. */
    private static void log(LimeCore.Result result) {
        for (LimeCore.Line line : result.lines) Log.i(TAG, line.toString());
    }
}

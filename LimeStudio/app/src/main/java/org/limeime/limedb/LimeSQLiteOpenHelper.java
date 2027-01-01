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

// Jeremy '12,4,7 derived from android SQLiteOpenHelper.java with stored in device or sdcard option
//and static dbconnection (all instances share the same db connection).

package org.limeime.limedb;

import android.content.Context;
import org.sqlite.database.sqlite.SQLiteDatabase;
import org.sqlite.database.sqlite.SQLiteDatabaseCorruptException;
import android.util.Log;

import org.limeime.R;
import org.limeime.global.LIME;
import org.limeime.global.LIMEPreferenceManager;
import org.limeime.global.LIMEUtilities;

import java.io.File;
import java.io.IOException;

//import org.sqlite.database.DatabaseErrorHandler;

/**
 * Lightweight replacement for Android's {@code SQLiteOpenHelper} used by LIME.
 *
 * <p>This helper provides application-specific database initialization logic
 * (copying a prepackaged database from resources), version upgrade handling,
 * and a shared static {@link org.sqlite.database.sqlite.SQLiteDatabase} instance
 * used across the app's database components.
 *
 * <p>Subclasses should implement {@link #onUpgrade(SQLiteDatabase, int, int)}
 * to migrate schema changes between versions.
 */
public abstract class LimeSQLiteOpenHelper {

	private final static boolean DEBUG = false;
	private final static String TAG = "LimeSQLiteOpenHelper";

    private final String mName;
   // private final CursorFactory mFactory;
    private final int mNewVersion;

    private final Context mContext;

    private static SQLiteDatabase mDatabase = null;
    private boolean mIsInitializing = false;
    //private LIMEPreferenceManager mLIMEPref;





    public LimeSQLiteOpenHelper(Context context, String name, int version) {
        
        if (version < 1) throw new IllegalArgumentException("Version must be >= 1, was " + version);

        mContext = context;
        mName = name;
        //mFactory = factory;
        mNewVersion = version;
        //mErrorHandler = errorHandler;

        //LIMEPreferenceManager mLIMEPref = new LIMEPreferenceManager(context.getApplicationContext());

    }


    public synchronized SQLiteDatabase getWritableDatabase() {
        // The keyboard and the settings have their own helpers for one file and one connection. Only one may
        // open it, or both would move it away.
        synchronized (LimeSQLiteOpenHelper.class) {
            try {
                return openWritableDatabase();
            } catch (SQLiteDatabaseCorruptException e) {
                // LIME must start, but the words of the user may still be readable with other tools.
                Log.e(TAG, "The database cannot be used, starting with the default one", e);
                File live = mContext.getDatabasePath(mName);
                return setAside(live, e instanceof ForeignDatabaseException) ? openWritableDatabase() : null;
            }
        }
    }

    private boolean setAside(File live, boolean foreign) {
        LimeDatabaseFile.leaveDamageNotice(mContext, foreign);
        boolean moved = foreign ? LimeDatabaseFile.setForeignAside(mContext, live) : LimeDatabaseFile.setAside(mContext, live);
        if (!moved) LimeDatabaseFile.clearDamageNotice(mContext);
        return moved;
    }

    /** Only after damage of a database of LIME. The notice stays if LIME is stopped in between, so the next start does this again. */
    private boolean recoverFromSafetyBackup(File live) {
        int notice = LimeDatabaseFile.damageNoticeText(mContext);
        if (notice == 0 || notice == R.string.database_foreign_notice) return false;
        String date = SafetyBackup.recover(mContext, live, mNewVersion, this::onUpgrade);
        if (date == null) return false;
        LimeDatabaseFile.leaveRecoveredNotice(mContext, date);
        return true;
    }

    /** The file is intact, but it does not have the tables of LIME. */
    private static class ForeignDatabaseException extends SQLiteDatabaseCorruptException {
        ForeignDatabaseException(String message) {
            super(message);
        }
    }

    private SQLiteDatabase openWritableDatabase() {

        if(DEBUG)
            Log.i(TAG,"getWritableDatabase()");
        if (mDatabase != null) {
            if (!mDatabase.isOpen()) {
                // darn! the user closed the database by calling mDatabase.close()
                mDatabase = null;
            } else if (!mDatabase.isReadOnly()) {
                return mDatabase;  // The database is already open for business
            }
        }

        // Jeremy '12,5,1. No longer support db on sdcard for modern android.
        

        // Initial Database
        // Copy DB file from Raw Dir to Database Dir
        File dbPath = mContext.getDatabasePath(mName);
        File destdir = dbPath.getParentFile();
        if (destdir != null && !destdir.exists() && !destdir.mkdirs()){
            Log.e(TAG, "Error in creating database directory");
        }

        final int minDatabaseSizeBytes = 10000; // Minimum valid database file size
        if (!dbPath.exists() || dbPath.length() < minDatabaseSizeBytes) {
            if (dbPath.exists()) {
                // Cut off. An empty file has nothing to keep.
                if (dbPath.length() == 0) LimeDatabaseFile.leaveDamageNotice(mContext, false);
                else if (!setAside(dbPath, false)) return null;
            }

            if (!recoverFromSafetyBackup(dbPath)) try {
                LimeDatabaseFile.installDefault(mContext, dbPath);

                // The preloaded database has new column user_score in the table related

                LIMEPreferenceManager mLIMEPref = new LIMEPreferenceManager(mContext.getApplicationContext());

                mLIMEPref.setParameter(LIME.DB_CHECK_RELATED_USERSCORE, true);

            } catch (IOException e) {
                Log.e(TAG, "Error in database operation", e);
            }
        }
        //File dbPath = mContext.getDatabasePath(mName);

        if(LIMEUtilities.isFileExist(dbPath.getAbsolutePath())==null) return null; //database file is not exist. return null Jeremy '12,5,1

        if (mIsInitializing) {
            throw new IllegalStateException("getWritableDatabase called recursively");
        }

        // If we have a read-only database open, someone could be using it
        // (though they shouldn't), which would cause a lock to be held on
        // the file, and our attempts to open the database read-write would
        // fail waiting for the file lock.  To prevent that, we acquire the
        // lock on the read-only database, which shuts out other users.

        boolean success = false;
        SQLiteDatabase db;
        //if (mDatabase != null) mDatabase. .lock();
        try {

        	// Not Android's default handler: it deletes lime.db, also if only an attached file is damaged.
        	// The mode WAL writes into the file, and one of another app must stay as it is. LIME looks at a file without this mode first.
        	if (!LimeDatabaseFile.isInWalMode(dbPath)) {
                try (SQLiteDatabase unchanged = LimeDatabaseFile.open(dbPath)) {
                    String missing = LimeDatabaseFile.missingInLime(unchanged);
                    if (missing != null) throw new ForeignDatabaseException(missing);
                }
            }
        	db = LimeDatabaseFile.openLive(dbPath);
        } catch (SQLiteDatabaseCorruptException e) {
            throw e;
        } catch (Exception e) {

            File ch = new File(dbPath.getAbsolutePath());
            Log.i("LIME", ch.getAbsolutePath());
            Log.i("LIME", ch.length()+"");

            Log.e(TAG, "Error in database operation", e);
        	return null; //return null if db opened failed.
        }
        try {
        	 mIsInitializing = true;
            // Before the upgrade, which needs these tables.
            String missing = LimeDatabaseFile.missingInLime(db);
            if (missing != null) throw new ForeignDatabaseException(missing);

            int version = db.getVersion();
            if(DEBUG)
            	Log.i(TAG,"getWritableDatabase(), db version= "+ version +"; newversion = " + mNewVersion + "WAL mode=" + db.isWriteAheadLoggingEnabled());
            if (version != mNewVersion) {
                db.beginTransaction();
                try {
                    onUpgrade(db, version, mNewVersion);
                    db.setVersion(mNewVersion);
                    db.setTransactionSuccessful();
                } finally {
                    db.endTransaction();
                }
            }

            onOpen();
            success = true;
            return db;
        } finally {
            mIsInitializing = false;
            if (success) {
                if(DEBUG) Log.i(TAG,"getWritableDatabse(), success in finally section");
                mDatabase = db;
                //return db;
            } else {
            	Log.i(TAG,"getWritableDatabse(), not success in finally section and db closed");

                if (db != null  && db.isOpen())
                    db.close();
            }
        }

    }


    /**
     * Close any open database object.
     */
    public synchronized void close() {
        if(DEBUG)
            Log.i(TAG,"close()");
        if (mIsInitializing) throw new IllegalStateException("Closed during initialization");

        synchronized (LimeSQLiteOpenHelper.class) {
            if (mDatabase != null && mDatabase.isOpen()) {
                mDatabase.close();
                mDatabase = null;
            }
        }
    }

    /**
     * Called when the database needs to be upgraded. The implementation
     * should use this method to drop tables, add tables, or do anything else it
     * needs to upgrade to the new schema version.
     *
     * <p>The SQLite ALTER TABLE documentation can be found
     * <a href="http://sqlite.org/lang_altertable.html">here</a>. If you add new columns
     * you can use ALTER TABLE to insert them into a live table. If you rename or remove columns
     * you can use ALTER TABLE to rename the old table, then create the new table and then
     * populate the new table with the contents of the old table.
     *
     * @param db The database.
     * @param oldVersion The old database version.
     * @param newVersion The new database version.
     */
    public abstract void onUpgrade(SQLiteDatabase db, int oldVersion, int newVersion);



    /**
     * Called when the database has been opened.  The implementation
     * should check {@link SQLiteDatabase#isReadOnly} before updating the
     * database.
     *
     */
    public void onOpen() {}


}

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

package org.limeime;

import android.annotation.SuppressLint;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.net.Uri;
import android.os.RemoteException;
import android.util.Log;

import androidx.core.content.ContextCompat;

import org.limeime.data.ImConfig;
import org.limeime.global.LIME;
import org.limeime.global.LIMEPreferenceManager;
import org.limeime.global.PreferenceBackupAdapter;
import org.limeime.global.LIMEProgressListener;
import org.limeime.global.LIMEUtilities;
import org.limeime.limedb.FirstStart;
import org.limeime.limedb.LimeDB;
import org.limeime.limedb.SafetyBackup;
import org.limeime.limedb.LimeFileException;
import org.limeime.ui.LIMESettings;

import org.json.JSONObject;
import net.lingala.zip4j.model.FileHeader;

import java.io.BufferedInputStream;
import java.io.BufferedOutputStream;
import java.io.EOFException;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InvalidClassException;
import java.io.ObjectInputStream;
import java.io.ObjectOutputStream;
import java.io.ObjectStreamClass;
import java.io.OutputStream;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import java.util.function.Predicate;
import java.util.zip.DataFormatException;
import java.util.zip.ZipEntry;
import java.util.zip.ZipInputStream;
import java.util.zip.ZipOutputStream;

//Jeremy '12,5,1 renamed from DBServer and change from service to ordinary class.
// Singleton pattern: Ensures only one instance exists and safely manages Application Context
public class  DBServer {
	private static final boolean DEBUG = false;
	private static final String TAG = "DBServer";
	/** In the cache, for files that the user chose or another app sent */
	public static final String IMPORT_FOLDER = "imports";
	private static final String UNZIP_FOLDER = "limehd";
	/** In the cache */
	private static final String BACKUP_FOLDER = "backup";
	
	// Singleton instance
	@SuppressLint("StaticFieldLeak")
    private static volatile DBServer instance = null;
	
	// Application Context - safe to store as static since ApplicationContext lives for app lifetime
	private final Context appContext;
	
	// Static context accessor for backward compatibility with static methods
	// Safe to store ApplicationContext in static field - it lives for app lifetime
	protected Context ctx = null;
	
	protected LimeDB datasource = null;  // LIMEDB for shared LIMEDB between DBServer instances
	protected LIMEPreferenceManager mLIMEPref;
	private final Object unzipLock = new Object();
	private String loadingTablename = "";  //Jeremy '12,6,2 change all variable to static for all instances to share these variables

	/**
	 * Private constructor to prevent direct instantiation.
	 * Use getInstance() instead.
	 * 
	 * @param context Context (will be converted to ApplicationContext)
	 */
    DBServer(Context context) {
		// Always use ApplicationContext to prevent memory leaks
		// ApplicationContext lives for the app lifetime, matching singleton lifetime
		this.appContext = context.getApplicationContext();
		
		if (ctx == null) {
			ctx = this.appContext;
			mLIMEPref = new LIMEPreferenceManager(this.appContext);
			if (datasource == null) {
				datasource = new LimeDB(this.appContext);
			}
		}
	}

	/**
	 * Get the singleton instance of DBServer.
	 * Thread-safe implementation using double-checked locking.
	 * 
	 * @param context Context (will be converted to ApplicationContext on first call)
	 * @return The singleton DBServer instance
	 */
	public static DBServer getInstance(Context context) {
		if (instance == null) {
			synchronized (DBServer.class) {
				if (instance == null) {
					deleteOldTemporaryFiles(context.getApplicationContext());
					instance = new DBServer(context);
				}
			}
		}
		return instance;
	}

	/** Starts the work on an existing database that can wait. It writes, so only the LIME app calls it, not the keyboard. */
	public void prepareDatabaseInBackground() {
		new Thread(() -> datasource.createMissingCodeIndexes(), "lime-indexes").start();
	}

	/**
	 * Deletes copies that a restore, a backup or an import could not delete, because LIME was stopped. They
	 * can be as big as the database. Only files with the names that LIME gives them.
	 */
	static void deleteOldTemporaryFiles(Context context) {
		String live = context.getDatabasePath(LIME.DATABASE_NAME).getPath();
		for (String copy : new String[]{live + ".restore_tmp", live + ".default_tmp"}) {
			for (String suffix : new String[]{"", "-journal", "-wal", "-shm"}) deleteFile(new File(copy + suffix));
		}
		File data = ContextCompat.getDataDir(context);
		if (data != null) {
			deleteFile(new File(data, LIME.SHARED_PREFS_BACKUP_NAME));
			deleteFile(new File(data, PreferenceBackupAdapter.MANIFEST_PATH));
		}
		// A safety copy that LIME could not finish.
		File[] parts = SafetyBackup.folder(context).listFiles((folder, name) -> name.endsWith(".part"));
		if (parts != null) for (File part : parts) deleteFile(part);
		File cache = context.getCacheDir();
		deleteFile(new File(cache, LIME.DATABASE_BACKUP_NAME));
		deleteTree(new File(cache, BACKUP_FOLDER));
		deleteFile(new File(cache, LIME.DATABASE_NAME)); // the default related words
		deleteFilesIn(new File(cache, UNZIP_FOLDER));
		deleteFilesIn(new File(cache, IMPORT_FOLDER));
		File[] files = cache.listFiles();
		if (files == null) return;
		for (File file : files) {
			// Downloaded tables, and the default database that is read for its related words.
			if (file.getName().matches("temp-?\\d+zip|default-?\\d+\\.db(-journal|-wal|-shm)?")) deleteFile(file);
		}
	}

	private static void deleteTree(File folder) {
		File[] files = folder.listFiles();
		if (files != null) for (File file : files) deleteTree(file);
		deleteFile(folder);
	}

	private static void deleteFilesIn(File folder) {
		File[] files = folder.listFiles();
		if (files != null) for (File file : files) deleteFile(file);
	}

	private static void deleteFile(File file) {
		if (file.isFile() && !file.delete()) Log.w(TAG, "Failed to delete " + file);
	}

	/** Deletes a file that was copied into the folder for imports. Other files stay. */
	public void deleteImportedCopy(File file) {
		if (file != null && new File(appContext.getCacheDir(), IMPORT_FOLDER).equals(file.getParentFile())) {
			deleteFile(file);
		}
	}

	/** See {@link LimeDB#damageNoticeText(Context)} */
	public static int damageNoticeText(Context context) {
		return LimeDB.damageNoticeText(context);
	}

	/** See {@link LimeDB#damageNoticeMessage(Context)} */
	public static String damageNoticeMessage(Context context) {
		return LimeDB.damageNoticeMessage(context);
	}

	/** See {@link LimeDB#clearDamageNotice(Context)} */
	public static void clearDamageNotice(Context context) {
		LimeDB.clearDamageNotice(context);
	}

	/**
	 * Get the singleton instance if already initialized.
	 * Use this when you're certain the instance has been created.
	 * 
	 * @return The singleton DBServer instance, or null if not initialized
	 */
	public static DBServer getInstance() {
		return instance;
	}


	/**
	 * Imports a text mapping file into the database table.
	 * 
	 * <p>This method imports text mapping files (.lime, .cin, or delimited text) into
	 * the specified database table. It delegates to {@link LimeDB#importTxtTable(String, LIMEProgressListener)}
	 * to perform the actual import operation.
	 * 
	 * <p>This method:
	 * <ul>
	 *   <li>Sets the filename for the import operation</li>
	 *   <li>Delegates to LimeDB.importTxtTable() for the actual import</li>
	 *   <li>Resets the SearchServer cache after import</li>
	 * </ul>
	 * 
	 * @param filename The path to the text mapping file to import
	 * @param tablename The table name to import data into (must be valid)
	 * @param progressListener Optional progress listener for import updates (can be null)
	 * @throws RemoteException if the import operation fails
	 */
	public void importTxtTable(String filename, String tablename, LIMEProgressListener progressListener) throws RemoteException {

		File sourcefile = new File(filename);
		importTxtTable(sourcefile, tablename, progressListener);
	}

	/**
	 * Imports a text mapping file into the database table.
	 * 
	 * <p>This method imports text mapping files (.lime, .cin, or delimited text) into
	 * the specified database table. It delegates to {@link LimeDB#importTxtTable(String, LIMEProgressListener)}
	 * to perform the actual import operation.
	 * 
	 * <p>This method:
	 * <ul>
	 *   <li>Sets the filename for the import operation</li>
	 *   <li>Delegates to LimeDB.importTxtTable() for the actual import</li>
	 *   <li>Resets the SearchServer cache after import</li>
	 * </ul>
	 * 
	 * @param sourcefile The text mapping file to import
	 * @param tablename The table name to import data into (must be valid)
	 * @param progressListener Optional progress listener for import updates (can be null)
	 */
	public void importTxtTable(File sourcefile, String tablename, LIMEProgressListener progressListener) {
		importTxtTable(sourcefile, tablename, false, progressListener);
	}

	/**
	 * Like {@link #importTxtTable(File, String, LIMEProgressListener)}.
	 *
	 * @param keepLearned See {@link LimeDB#importTable(File, String, boolean)}
	 */
	public void importTxtTable(File sourcefile, String tablename, boolean keepLearned, LIMEProgressListener progressListener) {
		if (DEBUG)
			Log.i(TAG, "importTxtTable() on " + loadingTablename);


		loadingTablename = tablename;


		datasource.setFinish(false);
		datasource.setFilename(sourcefile);

		//showNotificationMessage(ctx.getText(R.string.lime_setting_notification_loading) + "");
		datasource.importTxtTable(tablename, keepLearned, progressListener);
		//datasource.close();

		// Reset for SearchSrv
		//mLIMEPref.setResetCacheFlag(true);
		datasource.resetCache();
	}

	/**
	 * Exports a database table to a text mapping file with optional progress reporting.
	 * 
	 * <p>This method exports data from the specified database table to a text file.
	 * It delegates to {@link LimeDB#exportTxtTable(String, File, List, LIMEProgressListener)}
	 * to perform the actual export operation.
	 * 
	 * <p>This method:
	 * <ul>
	 *   <li>Validates the dbadapter is available</li>
	 *   <li>Delegates to LimeDB.exportTxtTable() for the actual export</li>
	 *   <li>Supports progress reporting through LIMEProgressListener</li>
	 * </ul>
	 * 
	 * @param table The table name to export (must be valid, use {@link LIME#DB_TABLE_RELATED} for related phrases)
	 * @param targetFile The target file to write to
	 * @param imConfigList List of Im objects containing IM configuration info (can be null, only used for regular tables)
	 * @param progressListener Progress listener for export updates (can be null)
	 * @return true if export successful, false otherwise
	 */
	public boolean exportTxtTable(String table, File targetFile, List<ImConfig> imConfigList, LIMEProgressListener progressListener) {
		if (datasource == null) {
			Log.e(TAG, "exportTxtTable(): datasource is null");
			return false;
		}
		return datasource.exportTxtTable(table, targetFile, imConfigList, progressListener);
	}

	/**
	 * Exports a database table to a text mapping file (backward compatibility).
	 * 
	 * <p>This is a convenience method that delegates to 
	 * {@link #exportTxtTable(String, File, List, LIMEProgressListener)} with null progress listener.
	 * 
	 * @param table The table name to export
	 * @param targetFile The target file to write to
	 * @param imConfigList List of Im objects containing IM configuration info
	 * @return true if export successful, false otherwise
	 */
	public boolean exportTxtTable(String table, File targetFile, List<ImConfig> imConfigList) {
		return exportTxtTable(table, targetFile, imConfigList, null);
	}

	/**
	 * Gets IM information for a specific field.
	 *
	 * <p>This method delegates to {@link LimeDB#getImConfig(String, String)} so DBServer
	 * callers can use the same metadata proxy surface as iOS DBServer.
	 *
	 * @param imCode The IM code (e.g., LIME.DB_TABLE_PHONETIC, LIME.DB_TABLE_DAYI)
	 * @param field The field name to retrieve
	 * @return The field value, or empty string if not found or database error
	 */
	public String getImConfig(String imCode, String field) {
		if (datasource == null) {
			Log.e(TAG, "getImConfig(): datasource is null");
			return "";
		}
		return datasource.getImConfig(imCode, field);
	}

	/**
	 * Sets IM information for a specific field.
	 *
	 * <p>This method delegates to {@link LimeDB#setImConfig(String, String, String)} so
	 * DBServer callers can store IM metadata without reaching into LimeDB directly.
	 *
	 * @param imCode The IM code (e.g., LIME.DB_TABLE_PHONETIC, LIME.DB_TABLE_DAYI)
	 * @param field The field name to set
	 * @param value The value to store
	 */
	public void setImConfig(String imCode, String field, String value) {
		if (datasource == null) {
			Log.e(TAG, "setImConfig(): datasource is null");
			return;
		}
		datasource.setImConfig(imCode, field, value);
	}

	/**
	 * LIME DB 105 IM-load-time fallback: backfills {@code imkeys}/{@code imkeynames} for a
	 * single standard table if missing, scoped to {@code table}. No-op when the table already
	 * has metadata, so it is safe to call on every load. Host-app only by construction — never
	 * call this from the keyboard service hot path. Mirrors iOS
	 * {@code DBServer.ensureStandardIMKeyMetadata(_:)}.
	 *
	 * <p>This method delegates to {@link LimeDB#ensureStandardIMKeyMetadata(String)}.
	 *
	 * @param table The IM table name to backfill (e.g. "dayi", "cj", "phonetic")
	 */
	public void ensureStandardIMKeyMetadata(String table) {
		if (datasource == null) {
			Log.e(TAG, "ensureStandardIMKeyMetadata(): datasource is null");
			return;
		}
		datasource.ensureStandardIMKeyMetadata(table);
	}

	/** The button 匯入預設字庫. See {@link LimeDB#importDefaultRelated()}. */
	public void importDefaultRelated() throws IOException {
		datasource.importDefaultRelated();
	}

	/**
	 * Imports the default related words. See {@link LimeDB#importDbRelated(File)}. For a file of the user,
	 * use {@link #importZippedDbRelated(File)}.
	 *
	 * @param sourcedb The source database file to import
	 */
	public void importDbRelated(File sourcedb){
        datasource.importDbRelated(sourcedb);
    }

	/**
	 * Imports a compressed related database file (.limedb) into the related table.
	 * 
	 * <p>This method unzips the compressed database file and then imports it into
	 * the related table. It handles the file operations (unzip) and delegates the
	 * actual database import to {@link LimeDB#importDb(File, List, boolean, boolean)}.
	 * 
	 * <p>This method:
	 * <ul>
	 *   <li>Unzips the compressed file to a temporary directory</li>
	 *   <li>Imports the only file in the zip</li>
	 *   <li>Resets the SearchServer cache after import</li>
	 * </ul>
	 * 
	 * @param compressedSourceDB The compressed database file (.limedb) to import
	 * @throws LimeFileException if nothing was imported. The existing data is then unchanged.
	 */
	public void importZippedDbRelated(File compressedSourceDB) {
		withUnzippedFile(compressedSourceDB, file -> datasource.importDb(file, null, true, true));
	}

	/**
	 * Imports a database file into the specified IM table.
	 * 
	 * <p>This method imports a database file into the specified input method table.
	 * It delegates to {@link LimeDB#importTable(File, String, boolean)} to perform
	 * the actual import operation.
	 * 
	 * @param sourceDbFile The source database file to import
	 * @param tableName The IM type (table name) to import data into
	 */
	public void importDb(File sourceDbFile, String tableName) {
		datasource.importTable(sourceDbFile, tableName, false);
	}

	/**
	 * Imports a compressed database file (.limedb) into the specified IM table.
	 * 
	 * <p>This method unzips the compressed database file and then imports it into
	 * the specified input method table. It handles the file operations (unzip)
	 * and delegates the actual database import to {@link LimeDB#importDb(File, List, boolean, boolean)}.
	 * 
	 * <p>This method:
	 * <ul>
	 *   <li>Unzips the compressed file to a temporary directory</li>
	 *   <li>Imports the only file in the zip into the specified table</li>
	 *   <li>Resets the SearchServer cache after import</li>
	 * </ul>
	 * 
	 * @param sourceDbFile The compressed database file (.limedb) to import
	 * @param tableName The IM type (table name) to import data into
	 * @throws LimeFileException if nothing was imported. The existing data is then unchanged.
	 */
	public void importZippedDb(File sourceDbFile, String tableName) {
		importZippedDb(sourceDbFile, tableName, false);
	}

	/**
	 * Like {@link #importZippedDb(File, String)}.
	 *
	 * @param keepLearned See {@link LimeDB#importTable(File, String, boolean)}
	 */
	public void importZippedDb(File sourceDbFile, String tableName, boolean keepLearned) {
		withUnzippedFile(sourceDbFile, file -> datasource.importTable(file, tableName, keepLearned));
	}

	private interface FileImport {
		void run(File file);
	}

	/** One at a time, because all imports use the same folder. */
	private void withUnzippedFile(File zip, FileImport fileImport) {
		synchronized (unzipLock) {
			File folder = new File(appContext.getCacheDir(), UNZIP_FOLDER);
			try {
				fileImport.run(unzipSingleFile(zip, folder));
			} finally {
				deleteFilesIn(folder);
			}
		}
	}

	private File unzipSingleFile(File zip, File unzipTargetDir) {
		List<String> files;
		try {
			files = LIMEUtilities.unzip(zip.getAbsolutePath(), unzipTargetDir.getAbsolutePath(), true);
		} catch (Exception e) {
			throw new LimeFileException(R.string.error_import_db, "the ZIP is damaged", e);
		}
		if (files.size() != 1) {
			throw new LimeFileException(R.string.error_import_db, "expected 1 file in the ZIP, found " + files.size());
		}
		return new File(files.get(0));
	}



	/**
	 * Get the data directory path, compatible with all API levels.
	 * Uses ContextCompat.getDataDir() which handles API level differences automatically.
	 */
	private String getDataDirPath() {
		File dataDir = ContextCompat.getDataDir(appContext);
		return dataDir != null ? dataDir.getAbsolutePath() : appContext.getFilesDir().getParent();
	}





    public void backupDatabase(Uri uri) throws RemoteException {
        if (DEBUG)
            Log.i(TAG, "backupDatabase()");

        File tempZip = new File(appContext.getCacheDir(), LIME.DATABASE_BACKUP_NAME);
        boolean backupSucceeded = false;

        try {
            writeBackupPackage(tempZip);
            // Copy temp zip to the User selected URI
            LIMEUtilities.writeDocument(appContext.getContentResolver(), tempZip, uri);
            backupSucceeded = true;

        } catch (Exception e) {
            Log.e(TAG, "Error backing up database", e);
            LIMEUtilities.deleteEmptyDocument(appContext.getContentResolver(), uri);
            showNotificationMessage(appContext.getText(R.string.l3_initial_backup_error) + "");
            throw new RemoteException(appContext.getString(R.string.error_backup_not_written));
        } finally {
            if (tempZip.exists() && !tempZip.delete()) Log.w(TAG, "Failed to delete temp zip file in finally");

            if (backupSucceeded) {
                showNotificationMessage(appContext.getText(R.string.l3_initial_backup_end) + "");
            }
        }



    }

    /** The database and the settings, as a package that a restore reads. */
    private void writeBackupPackage(File zip) throws Exception {
        // Everything that goes into the ZIP, with the same paths as in the folder of the app
        File folder = new File(appContext.getCacheDir(), BACKUP_FOLDER);
        String databasePath = "/databases/" + LIME.DATABASE_NAME;
        List<String> backupFileList = Arrays.asList(databasePath, LIME.SHARED_PREFS_BACKUP_NAME, PreferenceBackupAdapter.MANIFEST_PATH);
        try {
            deleteTree(folder);
            for (String path : backupFileList) {
                File parent = new File(folder, path).getParentFile();
                if (parent != null && !parent.isDirectory() && !parent.mkdirs()) throw new IOException("cannot make " + parent);
            }
            backupDefaultSharedPreference(new File(folder, LIME.SHARED_PREFS_BACKUP_NAME));
            backupPreferenceCompatibilityManifest(new File(folder, PreferenceBackupAdapter.MANIFEST_PATH));
            datasource.writeBackup(new File(folder, databasePath));
            LIMEUtilities.zip(zip.getAbsolutePath(), backupFileList, folder.getPath(), true);
            if (!zip.exists() || zip.length() == 0) {
                throw new IOException("Backup archive was not created or is empty");
            }
        } finally {
            deleteTree(folder);
        }
    }

    public void restoreDatabase(Uri uri) throws IOException {
        if (DEBUG)
            Log.i(TAG, "restoreDatabase(Uri) Starting....");

        File tempZip = new File(appContext.getCacheDir(), LIME.DATABASE_BACKUP_NAME);
        try {
            copyBackup(uri, tempZip);
            restoreDatabase(tempZip.getAbsolutePath());
        } finally {
            if (tempZip.exists() && !tempZip.delete()) Log.w(TAG, "Failed to delete the copy of the backup");
        }
    }

    private void copyBackup(Uri uri, File target) throws IOException {
        try (InputStream input = appContext.getContentResolver().openInputStream(uri)) {
            if (input == null) {
                throw new FileNotFoundException("Could not open input stream for URI: " + uri);
            }
            copyToFile(input, target);
            // Reject zero-byte copies — Android Uri import can silently produce empty files
            if (target.length() == 0) {
                throw new IOException("copied backup archive is empty (0 bytes)");
            }
        } catch (IOException | RuntimeException e) {
            Log.e(TAG, "Error copying the backup", e);
            String message = appContext.getString(R.string.error_file_copy);
            showNotificationMessage(message);
            throw new IOException(message, e);
        }
    }

	public void restoreDatabase(String srcFilePath) throws IOException {
		File check = new File(srcFilePath);
        String dataDir = getDataDirPath();

		if (!check.exists()) {
			showNotificationMessage(appContext.getText(R.string.error_restore_not_found) + "");
			throw new FileNotFoundException("Restore source file not found: " + srcFilePath);
		}

		// Without a copy of the present data, nothing starts.
		File safety;
		try {
			safety = SafetyBackup.write(appContext, this::writeBackupPackage);
		} catch (Exception e) {
			Log.e(TAG, "Error making the safety backup, no restore", e);
			String message = appContext.getString(R.string.error_safety_backup);
			showNotificationMessage(message);
			throw new IOException(message, e);
		}

		//restore shared preference
		File sharedPref = new File(dataDir, LIME.SHARED_PREFS_BACKUP_NAME);
		File preferenceManifest = new File(dataDir, PreferenceBackupAdapter.MANIFEST_PATH);

		// Everything that can fail happens with a copy beside the live database.
		File copy = new File(ctx.getDatabasePath(LIME.DATABASE_NAME).getPath() + ".restore_tmp");
		boolean restoreSucceeded = false;
		try {
			deleteRestoreFiles(copy, sharedPref, preferenceManifest);
			restoreFullBackupEntries(check, copy, sharedPref, preferenceManifest);
			datasource.restoreFrom(copy);
			restoreSucceeded = true;
			SafetyBackup.trim(appContext);
		} catch (Exception e) {
			Log.e(TAG, "Error restoring the database, the old one stays", e);
			int message = e instanceof LimeFileException ? ((LimeFileException) e).messageId
					: isDamagedZip(e) ? R.string.error_restore_file : R.string.error_restore_failed;
			showNotificationMessage(appContext.getString(message));
			// The old data is still there, so the new copy must not push out an older one later. If the new file does not
			// open, this copy has the only good data of now.
			if (message != R.string.error_restore_not_opened && safety.exists() && !safety.delete()) {
				Log.w(TAG, "Failed to delete " + safety);
			}
			throw new IOException(appContext.getString(message), e);
		} finally {
			if (!restoreSucceeded) deleteRestoreFiles(copy, sharedPref, preferenceManifest);
		}

		showNotificationMessage(appContext.getText(R.string.l3_initial_restore_end) + "");

		JSONObject manifest = restorePreferenceCompatibilityManifest(preferenceManifest);
		if (manifest == null) {
			restoreDefaultSharedPreference(sharedPref);
		}
		//Delete the shared preference backup file after restored.
		if(sharedPref.exists() && !sharedPref.delete()) Log.w(TAG, "Failed to delete shared preferences backup file after restore");
		if(preferenceManifest.exists() && !preferenceManifest.delete()) Log.w(TAG, "Failed to delete preference manifest after restore");
		//mLIMEPref.setResetCacheFlag(true);
		org.limeime.SearchServer.resetCache(true);

		// Check and upgrade the database table
		datasource.checkAndUpdateRelatedTable();
		datasource.createMissingCodeIndexes();
		datasource.ensureCurrentDatabase();
		if (PreferenceBackupAdapter.isFromIphone(manifest)) datasource.fitRestoredPhoneticLayout();
	}

	public static boolean isFirstStartEnabled() {
		return FirstStart.enabled;
	}

	/** See {@link LimeDB#prepareModel()}. */
	public void prepareModel() throws IOException {
		datasource.prepareModel();
	}

	/** See {@link LimeDB#needsFirstStart()}. */
	public boolean needsFirstStart() {
		return datasource.needsFirstStart();
	}

	/** See {@link LimeDB#isFirstStartPaused()}. */
	public boolean isFirstStartPaused() {
		return datasource.isFirstStartPaused();
	}

	/** See {@link LimeDB#runFirstStart()}. */
	public boolean runFirstStart() throws IOException {
		return datasource.runFirstStart();
	}

	/** Errors of reading the ZIP. A failed write, for example on a full disk, is a plain IOException. */
	private static boolean isDamagedZip(Exception e) {
		return e instanceof net.lingala.zip4j.exception.ZipException || e instanceof EOFException
				|| e.getCause() instanceof DataFormatException;
	}

	private void deleteRestoreFiles(File copy, File sharedPref, File preferenceManifest) {
		for (File file : new File[]{copy, new File(copy.getPath() + "-journal"), new File(copy.getPath() + "-wal"),
				new File(copy.getPath() + "-shm"), sharedPref, preferenceManifest}) {
			if (file.exists() && !file.delete()) Log.w(TAG, "Failed to delete " + file);
		}
	}

	/** If the user packed the backup again, the folder of the backup comes first in the names. */
	private void restoreFullBackupEntries(File zipFile, File databaseFile, File sharedPref, File preferenceManifest) throws IOException {
		try (net.lingala.zip4j.ZipFile zip4jFile = new net.lingala.zip4j.ZipFile(zipFile)) {
			String database = null;
			for (FileHeader fileHeader : zip4jFile.getFileHeaders()) {
				String name = normalizeBackupEntryName(fileHeader.getFileName());
				if (fileHeader.isDirectory() || !LIME.DATABASE_NAME.equals(lastPathComponent(name))) continue;
				if (database != null) throw new LimeFileException(R.string.error_restore_several, "more than one lime.db");
				database = name;
			}
			if (database == null) throw new LimeFileException(R.string.error_restore_file, "no lime.db in the archive");

			for (FileHeader fileHeader : zip4jFile.getFileHeaders()) {
				if (fileHeader.isDirectory()) continue;
				String name = normalizeBackupEntryName(fileHeader.getFileName());
				File target;
				if (name.equals(database)) {
					target = databaseFile;
				} else if (name.equals(database + "-journal")) {
					// SQLite finds the journal of an old backup only under this name.
					target = new File(databaseFile.getPath() + "-journal");
				} else if (LIME.SHARED_PREFS_BACKUP_NAME.equals(lastPathComponent(name))) {
					target = sharedPref;
				} else if (("/" + name).endsWith("/" + PreferenceBackupAdapter.MANIFEST_PATH)) {
					target = preferenceManifest;
				} else {
					continue;
				}
				try (InputStream input = zip4jFile.getInputStream(fileHeader)) {
					copyToFile(input, target);
				}
			}
		}
	}

	private String normalizeBackupEntryName(String name) {
		if (name == null) return "";
		String normalized = name.replace('\\', '/');
		while (normalized.startsWith("/")) {
			normalized = normalized.substring(1);
		}
		return normalized;
	}

	private String lastPathComponent(String path) {
		if (path == null || path.isEmpty()) return "";
		int slash = path.lastIndexOf('/');
		return slash >= 0 ? path.substring(slash + 1) : path;
	}

	private void copyToFile(InputStream input, File target) throws IOException {
		File parent = target.getParentFile();
		if (parent != null && !parent.exists() && !parent.mkdirs()) {
			throw new IOException("Failed to create restore target directory: " + parent.getAbsolutePath());
		}

		try (OutputStream output = new BufferedOutputStream(new FileOutputStream(target))) {
			byte[] buffer = new byte[LIME.BUFFER_SIZE_4KB];
			int read;
			while ((read = input.read(buffer)) != -1) {
				output.write(buffer, 0, read);
			}
		}
	}

    private void backupPreferenceCompatibilityManifest(File manifestFile) {
        if (manifestFile == null) return;
        File parent = manifestFile.getParentFile();
        if (parent != null && !parent.exists() && !parent.mkdirs()) {
            Log.w(TAG, "Failed to create preference manifest directory");
            return;
        }
        if (manifestFile.exists() && !manifestFile.delete()) {
            Log.w(TAG, "Failed to delete existing preference manifest");
        }

        try {
            try (OutputStream output = new FileOutputStream(manifestFile)) {
                output.write(PreferenceBackupAdapter.exportManifestBytes(appContext));
            }
        } catch (IOException | org.json.JSONException e) {
            Log.e(TAG, "Error writing preference manifest", e);
        }
    }

    /** Null if no settings were restored from it. */
    private JSONObject restorePreferenceCompatibilityManifest(File manifestFile) {
        if (manifestFile == null || !manifestFile.exists()) return null;
        try (InputStream input = new FileInputStream(manifestFile)) {
            JSONObject manifest = PreferenceBackupAdapter.readManifest(input);
            return PreferenceBackupAdapter.restoreManifest(appContext, manifest) ? manifest : null;
        } catch (IOException | org.json.JSONException e) {
            Log.e(TAG, "Error restoring preference manifest", e);
            return null;
        }
    }

	public void backupDefaultSharedPreference(File sharePrefs) {
		if(sharePrefs.exists() && !sharePrefs.delete()) Log.w(TAG, "Failed to delete existing shared preferences backup file");

		ObjectOutputStream output = null;
		try {
			output = new ObjectOutputStream(new FileOutputStream(sharePrefs));
			SharedPreferences pref = appContext.getSharedPreferences(appContext.getPackageName() + "_preferences", Context.MODE_PRIVATE);
			output.writeObject(pref.getAll());

		} catch (IOException e) {
			Log.e(TAG, "Error backing up shared preferences", e);
		} finally {
			try {
				if (output != null) {
					output.flush();
					output.close();
				}
			} catch (IOException ex) {
				Log.e(TAG, "Error closing shared preferences backup stream", ex);
			}
		}

	}

    @SuppressWarnings("unchecked")
	public void restoreDefaultSharedPreference(File sharePrefs )
	{
        try (ObjectInputStream inputStream = new LegacyPreferenceObjectInputStream(new FileInputStream(sharePrefs))) {
            try {
                SharedPreferences present = appContext.getSharedPreferences(appContext.getPackageName() + "_preferences", Context.MODE_PRIVATE);
                SharedPreferences.Editor prefEdit = present.edit();
                prefEdit.clear();
                Map<String, ?> entries = (Map<String, ?>) inputStream.readObject();
                // An old backup may lack them. Then the present ones stay.
                for (String key : new String[]{"keyboard_list", "keyboard_state"}) {
                    if (!entries.containsKey(key) && present.contains(key)) prefEdit.putString(key, present.getString(key, null));
                }
                for (Map.Entry<String, ?> entry : entries.entrySet()) {
                    Object v = entry.getValue();
                    String key = entry.getKey();

                    if ("PAYMENT_FLAG".equals(key)) {
                        continue;
                    }

                    if (v instanceof Boolean)
                        prefEdit.putBoolean(key, (Boolean) v);
                    else if (v instanceof Float)
                        prefEdit.putFloat(key, (Float) v);
                    else if (v instanceof Integer)
                        prefEdit.putInt(key, (Integer) v);
                    else if (v instanceof Long)
                        prefEdit.putLong(key, (Long) v);
                    else if (v instanceof String)
                        prefEdit.putString(key, ((String) v));
                }
                prefEdit.apply();

            } catch (IOException | ClassNotFoundException e) {
                Log.e(TAG, "Error restoring shared preferences", e);
            }
        } catch (IOException ex) {
            Log.e(TAG, "Error reading shared preferences backup file", ex);
        }
	}

    private static final class LegacyPreferenceObjectInputStream extends ObjectInputStream {
        LegacyPreferenceObjectInputStream(InputStream input) throws IOException {
            super(input);
        }

        @Override
        protected Class<?> resolveClass(ObjectStreamClass desc) throws IOException, ClassNotFoundException {
            Class<?> resolvedClass = super.resolveClass(desc);
            if (isAllowedLegacyPreferenceClass(resolvedClass)) {
                return resolvedClass;
            }
            throw new InvalidClassException(desc.getName(), "Class is not allowed in legacy preference backup");
        }

        private static boolean isAllowedLegacyPreferenceClass(Class<?> clazz) {
            if (clazz.isPrimitive()) return true;
            if (clazz.isArray()) {
                Class<?> componentType = clazz.getComponentType();
                return componentType == Object.class || isAllowedLegacyPreferenceClass(componentType);
            }
            if (clazz == String.class) return true;
            if (Number.class.isAssignableFrom(clazz) || clazz == Boolean.class || clazz == Character.class) return true;
            if (isAllowedMapInternal(clazz.getName())) return true;
            return clazz.getName().startsWith("java.util.") && Map.class.isAssignableFrom(clazz);
        }

        private static boolean isAllowedMapInternal(String className) {
            return className.startsWith("java.util.HashMap$")
                    || className.startsWith("java.util.LinkedHashMap$")
                    || className.startsWith("java.util.Hashtable$");
        }
    }











	/*
	 * Decompress retrieved file to target folder
	 */
	public void unzip(File sourceFile, String targetFolder, String targetFile, boolean removeOriginal){
		if(DEBUG)
			Log.i(TAG, "unzip(), souce = " + sourceFile.toString() +	", target = " + targetFolder + "/" + targetFile);

		try {

			File targetFolderObj = new File(targetFolder);
			if(!targetFolderObj.exists() &&
				!targetFolderObj.mkdirs()) {
				Log.w(TAG, "Failed to create target folder");
			}

			// Use try-with-resources to ensure streams are closed even if exceptions occur
			try (FileInputStream fis = new FileInputStream(sourceFile)) {
				ZipInputStream zis = getZipInputStream(targetFile, fis, targetFolderObj);
				zis.close();
			}

			if(removeOriginal && !sourceFile.delete()) Log.w(TAG, "Failed to delete original source file");
        } catch (Exception e) {
			showNotificationMessage(appContext.getText(R.string.l3_initial_download_failed)+ "");
			Log.e(TAG, "Error compressing file", e);
		}
    }

    private ZipInputStream getZipInputStream(String targetFile, FileInputStream fis, File targetFolderObj) throws IOException {
        ZipInputStream zis = new ZipInputStream(new BufferedInputStream(fis));
        //ZipEntry entry;
        while (( zis.getNextEntry()) != null) {

            int size;
            byte[] buffer = new byte[LIME.BUFFER_SIZE_2KB];

            File OutputFile = new File(targetFolderObj.getAbsolutePath() + File.separator + targetFile);
            if(OutputFile.exists() && !OutputFile.delete()) Log.w(TAG, "Failed to delete existing output file");

            // Use try-with-resources to ensure streams are closed even if exceptions occur
            try (FileOutputStream fos = new FileOutputStream(OutputFile);
                 BufferedOutputStream bos = new BufferedOutputStream(fos, buffer.length)) {
                while ((size = zis.read(buffer, 0, buffer.length)) != -1) {
                    bos.write(buffer, 0, size);
                }
                bos.flush();
            }

            //Log.i("ART","uncompress Output File:"+OutputFile.getAbsolutePath() + " / " + OutputFile.length());

        }
        return zis;
    }

    public void zip(File sourceFile, String targetFolder, String targetFile){
		if(DEBUG)
			Log.i(TAG, "zip(), source = " + sourceFile.toString() +
					", target = " + targetFolder + "/" + targetFile);
		try{
			final int BUFFER = LIME.BUFFER_SIZE_2KB;

			File targetFolderObj = new File(targetFolder);
			if(!targetFolderObj.exists()&&
				targetFolderObj.mkdirs()) {
				Log.w(TAG, "Failed to create target folder");
			}


		// If source doesn't exist, do not create output zip file â fail fast
		if (sourceFile == null || !sourceFile.exists() || !sourceFile.isFile()) {
			Log.e(TAG, "zip(): source file does not exist: " + sourceFile);
			return;
		}

		File OutputFile = new File(targetFolderObj.getAbsolutePath() + File.separator + targetFile);
			if(OutputFile.exists() && !OutputFile.delete()) Log.w(TAG, "Failed to delete existing output file for compression");

			byte[] data = new byte[BUFFER];

			// Use try-with-resources to ensure streams are closed even if exceptions occur
			try (FileOutputStream dest = new FileOutputStream(OutputFile);
			     ZipOutputStream out = new ZipOutputStream(new BufferedOutputStream(dest));
			     FileInputStream fi = new FileInputStream(sourceFile);
			     BufferedInputStream origin = new BufferedInputStream(fi, BUFFER)) {
				// Use only the file name for the zip entry to avoid absolute paths
				// which are rejected by Android's SafeZipPathValidatorCallback.
				ZipEntry entry = new ZipEntry(sourceFile.getName());
				out.putNextEntry(entry);
				int count;
				while((count = origin.read(data, 0, BUFFER)) != -1) {
					out.write(data, 0, count);
				}
			}


		} catch(Exception e) {
			Log.e(TAG, "Error compressing file", e);
		}
	}


	//Jeremy '12,4,23 rewriting using alert notification builder in LIME utilities to replace the deprecated method
	private void showNotificationMessage(String message) {
		Intent i;
		i = new Intent(appContext, LIMESettings.class);

		LIMEUtilities.showNotification(
				appContext, true, appContext.getText(R.string.ime_setting), message, i);

	}


	public boolean isDatabseOnHold() {
		return datasource.isDatabaseOnHold();
	}


	/**
	 * Exports an IM database to a zipped file for sharing.
	 * 
	 * <p>This method centralizes all file operations for exporting IM databases:
	 * <ul>
	 *   <li>Creates cache directory if needed</li>
	 *   <li>Deletes existing files</li>
	 *   <li>Copies blank database template from raw resources</li>
	 *   <li>Prepares backup using LimeDB</li>
	 *   <li>Zips the database file</li>
	 * </ul>
	 * 
	 * <p>This replaces the file operations previously in ShareDbRunnable.
	 * 
	 * @param tableName The IM type to export (e.g., "custom", "cj")
	 * @param targetDbFile The target file to write the zipped database to
	 * @param progressCallback Optional callback for progress updates (can be null)
	 * @return The zipped database file, or null if error
	 */
	public File exportZippedDb(String tableName, File targetDbFile, Runnable progressCallback) {
		if (tableName == null || targetDbFile == null) {
			Log.e(TAG, "exportZippedDb(): Invalid parameters");
			return null;
		}

		return exportZipped(tableName, org.limeime.R.raw.blank, targetDbFile, progressCallback,
				file -> datasource.prepareBackup(file, Collections.singletonList(tableName), false));
	}

	/**
	 * Exports the related phrase database to a zipped file for sharing.
	 * 
	 * <p>This method centralizes all file operations for exporting related phrase databases:
	 * <ul>
	 *   <li>Creates cache directory if needed</li>
	 *   <li>Deletes existing files</li>
	 *   <li>Copies blank database template from raw resources</li>
	 *   <li>Prepares backup using LimeDB</li>
	 *   <li>Zips the database file</li>
	 * </ul>
	 * 
	 * <p>This replaces the file operations previously in ShareRelatedDbRunnable.
	 * 
	 * @param targetFile The target file to write the zipped database to
	 * @param progressCallback Optional callback for progress updates (can be null)
	 * @return The zipped database file, or null if error
	 */
	public File exportZippedDbRelated(File targetFile, Runnable progressCallback) {
		if (targetFile == null) {
			Log.e(TAG, "exportZippedDbRelated(): Invalid parameters");
			return null;
		}

		return exportZipped(LIME.DB_TABLE_RELATED, org.limeime.R.raw.blankrelated, targetFile, progressCallback,
				file -> datasource.prepareBackup(file, null, true));
	}

	/** @return null if the export is not complete or has no rows. Then no file stays. */
	private File exportZipped(String table, int template, File target, Runnable progressCallback, Predicate<File> copyRows) {
		File cacheDir = appContext.getExternalCacheDir();
		File dbFile = new File(cacheDir != null ? cacheDir : appContext.getCacheDir(), table + LIME.DATABASE_EXT);
		boolean complete = false;
		try {
			delete(dbFile);
			delete(target);
			if (progressCallback != null) {
				progressCallback.run();
			}
			LIMEUtilities.copyRAWFile(appContext.getResources().openRawResource(template), dbFile);
			// The copy comes first: it waits for the end of a replacement, and the count only for 5 seconds.
			if (copyRows.test(dbFile) && (table.equals(LIME.DB_TABLE_RELATED) ? datasource.countRelatedForManagement(null) : datasource.countRecords(table, null, null)) > 0) {
				LIMEUtilities.zip(target.getAbsolutePath(), dbFile.getAbsolutePath(), true);
				complete = true;
			}
		} catch (Exception e) {
			Log.e(TAG, "exportZipped(): Error exporting " + table, e);
		} finally {
			delete(dbFile);
			if (!complete) delete(target);
		}
		return complete ? target : null;
	}

	private static void delete(File file) {
		if (file.exists() && !file.delete()) {
			Log.e(TAG, "Error deleting " + file.getName());
		}
	}

}

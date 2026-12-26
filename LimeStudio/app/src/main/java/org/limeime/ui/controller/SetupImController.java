package org.limeime.ui.controller;

import android.content.Context;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.net.NetworkInfo;
import android.net.Uri;
import android.os.Build;
import android.util.Log;
import android.os.Handler;
import android.os.Looper;

import org.limeime.data.ImConfig;
import org.limeime.ui.view.LIMESettingsView;
import org.limeime.DBServer;
import org.limeime.SearchServer;
import org.limeime.ui.NavigationManager;
import org.limeime.global.LIME;
import org.limeime.global.LIMEUtilities;
import org.limeime.limedb.LimeFileException;
import org.limeime.R;

import org.limeime.ui.dialog.ImportDialog;

import androidx.core.util.Supplier;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Controller responsible for IM setup and import/export operations.
 *
 * <p>Handles initialization of IM-related menu items, button state management,
 * import/export, backup/restore flows, and provides view callback wiring for
 * the setup UI.
 */
public class SetupImController extends BaseController implements ImportDialog.OnImportIMSelectedListener {
    private static final String TAG = "SetupImController";
    
    private final Context context;
    private final DBServer dbServer;
    private final SearchServer searchServer;
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    
    private LIMESettingsView settingsView;
    private NavigationManager navigationManager;

    private File fileToImport;
    
    public SetupImController(Context context, DBServer dbServer, SearchServer searchServer) {
        this.context = context.getApplicationContext();
        this.dbServer = dbServer;
        this.searchServer = searchServer;
    }
    
    public void setSettingsView(LIMESettingsView view) {
        this.settingsView = view;
    }
    
    public void setNavigationManager(NavigationManager manager) {
        this.navigationManager = manager;
    }
    
    /**
     * Sets the file to import (called by IntentHandler or LIMESettings).
     * @param file The file to import
     */
    public void setFileToImport(File file) {
        this.fileToImport = file;
    }


    /** For the files that the user chose, or another app sent. */
    private File importFolder() {
        return new File(context.getCacheDir(), DBServer.IMPORT_FOLDER);
    }

    private void deleteImportedCopy(File file) {
        if (dbServer != null) dbServer.deleteImportedCopy(file);
    }

    /**
     * Copies a chosen file into the cache, so that it can be imported.
     *
     * @param name The name for the copy.
     * @return the copy, or null if the file cannot be read or copied. The user has then seen an error.
     */
    public File copyForImport(Uri uri, String name) {
        return refuseIfBusy() ? null : copyChosenFile(uri, name);
    }

    private File copyChosenFile(Uri uri, String name) {
        String plainName = LIMEUtilities.plainFileName(name);
        File copy = new File(importFolder(), plainName.isEmpty() ? "tmpfile" : plainName);
        try (InputStream input = context.getContentResolver().openInputStream(uri)) {
            if (input == null) throw new IOException("no content");
            File folder = importFolder();
            if (!folder.isDirectory() && !folder.mkdirs()) throw new IOException("no folder for imports");
            try (OutputStream output = new FileOutputStream(copy)) {
                byte[] buffer = new byte[LIME.BUFFER_SIZE_64KB];
                int length;
                while ((length = input.read(buffer)) != -1) output.write(buffer, 0, length);
            }
            return copy;
        } catch (IOException | RuntimeException e) { // Other apps throw all kinds, for example SecurityException.
            if (copy.exists() && !copy.delete()) Log.w(TAG, "Cannot delete " + copy);
            handleError(settingsView, context.getString(R.string.error_file_copy), e);
            return null;
        }
    }

    /**
     * Callback method called when user selects a IM table for import in ImportDialog.
     * 
     * <p>This method is called after the user selects which IM table to import the
     * file into. It imports .lime/.cin as text mappings and .limedb/.zip as zipped DB.
     * 
     * @param tableName The IM table selected for import
     * @param restoreUserRecords If true, restores user-learned records from backup table after import
     */

    @Override
    public void onImportDialogImSelected(String tableName, boolean restoreUserRecords) {
        if (fileToImport == null) {
            Log.e(TAG, "No file set for import");
            handleError(settingsView, "No file selected for import", null);
            return;
        }
        File file = fileToImport;
        startImport(() -> file, tableName, restoreUserRecords, !isZippedImportFile(file.getName()), () -> { });
    }

    public static boolean isZippedImportFile(String fileName) {
        if (fileName == null) {
            return false;
        }
        String lowerName = fileName.toLowerCase(java.util.Locale.US);
        return lowerName.endsWith(".limedb") || lowerName.endsWith(".zip");
    }

    public void loadNavigationMenu() {
        if (searchServer == null || navigationManager == null) {
            return;
        }
        try {
            navigationManager.setImConfigFullNameList(searchServer.getImConfigList(null, LIME.IM_FULL_NAME));
        } catch (Exception e) {
            Log.e(TAG, "Failed to refresh IM navigation list", e);
        }
    }

    public Map<String, Boolean> loadButtonStates() {
        Map<String, Boolean> buttonStates = new HashMap<>();
        // Skip loading if server is not initialized (e.g., in test mode)
        if (searchServer == null) {
            return buttonStates;
        }
        
        try {
            List<ImConfig> imConfigList = searchServer.getImConfigList(null, LIME.IM_FULL_NAME);
            for (ImConfig imConfig : imConfigList) {
                String imName = imConfig.getCode();
                if (imName != null) {
                    String amount = searchServer.getImConfig(imName, "amount");
                    boolean isAvailable = amount != null && !amount.isEmpty() && !amount.equals("0");
                    buttonStates.put(imName, isAvailable);
                }
            }

            try {
                refreshSetupImButtonStates();
            } catch (Exception updateException) {
                Log.e(TAG, "Failed to update button states", updateException);
            }

        } catch (Exception e) {
            Log.e(TAG, "Failed to load button states", e);
                        }
        return buttonStates;
    }

    public List<ImConfig> getImConfigList() {
        List<ImConfig> result = searchServer.getImConfigList(null, LIME.IM_FULL_NAME);
        return result != null ? result : java.util.Collections.emptyList();
    }
    
    public void onNavigationItemSelected(int position) {
        if (navigationManager != null) {
            navigationManager.navigateToFragment(position);
        }
    }


    
    public boolean isValidTableName(String tableName) {
        try {
            return searchServer.isValidTableName(tableName);
        } catch (Exception e) {
            handleError(settingsView, "Table name validation failed", e);
            return false;
        }
    }

    public int countRecords(String tableName) {
        try {
            return searchServer.countRecords(tableName);
        } catch (Exception e) {
            handleError(settingsView, "Failed to count records", e);
            return 0;
        }
    }

    public void clearTable(String tableName, boolean backupUserRecords) {
        if (backupUserRecords) {
            searchServer.backupUserRecords(tableName);
        }
        searchServer.clearTable(tableName);
        refreshSetupImButtonStates();
    }

    /**
     * Performs a complete backup of the database to the specified URI.
     * This includes backing up custom user records and the entire database.
     * 
     * @param uri The URI where the backup should be saved
     */
    public void performBackup(Uri uri) throws Exception {
        DataTask task = beginOrThrow(R.string.setup_progress_backup);
        try {
            showProgress(settingsView, context.getString(R.string.setup_progress_backup));
            dbServer.backupDatabase(uri);
        } catch (Exception e) {
            handleError(settingsView, "Failed to backup database", e);
            throw e;
        } finally {
            task.end();
            hideProgress(settingsView);
        }
    }

    /**
     * Performs a complete restore of the database from the specified URI.
     * This includes restoring all IM tables, related phrases, and shared preferences.
     * 
     * @param uri The URI of the backup file to restore from
     */
    public void performRestore(Uri uri) throws Exception {
        DataTask task = beginOrThrow(R.string.setup_progress_restore);
        try {
            restore(uri);
        } finally {
            task.end();
        }
    }

    /** Like {@link #performRestore}, in the background. The page of the database shows the result. */
    public void startRestore(Uri uri) {
        run(begin(R.string.setup_progress_restore), () -> {
            try {
                restore(uri);
                return context.getString(R.string.db_status_restore_ok);
            } catch (Exception e) { // The user has seen the reason already.
                return context.getString(R.string.db_status_restore_fail, reason(e));
            }
        });
    }

    private String reason(Exception e) {
        return e.getMessage() != null ? e.getMessage() : context.getString(R.string.error_restore_failed);
    }

    private void restore(Uri uri) throws Exception {
        try {
            showProgress(settingsView, context.getString(R.string.setup_progress_restore));
            dbServer.restoreDatabase(uri);
            hideProgress(settingsView);

            // Refresh the menu and UI after restore
            refreshNavigationMenu();
            refreshSetupImButtonStates();
        } catch (Exception e) {
            handleError(settingsView, reason(e), e);
            hideProgress(settingsView);
            throw e;
        }
    }

    /**
     * Imports the default related database from raw resources.
     * 
     * <p>This method imports the default related database file from raw resources.
     * The default related database is always zipped, so this method handles the
     * unzip operation before importing.
     * 
     * <p>This method:
     * <ul>
     *   <li>Copies the zipped database file from raw resources to a temporary location</li>
     *   <li>Delegates to DBServer.importDbRelated() </li>
     * </ul>
     *
     * @return true if the words were imported. If not, the user has seen an error.
     */
    public boolean importDbDefaultRelated() {
        DataTask task = begin(R.string.setup_im_import_related_default);
        if (task == null) return false;
        try {
            return importDefaultRelated();
        } finally {
            task.end();
        }
    }

    /** Like {@link #importDbDefaultRelated}, in the background. */
    public void startDefaultRelatedImport(Runnable onSuccess) {
        run(begin(R.string.setup_im_import_related_default), () -> {
            if (importDefaultRelated()) mainHandler.post(onSuccess);
            return null;
        });
    }

    private boolean importDefaultRelated() {
        File limeDbPath = new File(context.getCacheDir(), LIME.DATABASE_NAME);
        try {
            showProgress(settingsView, context.getString(R.string.setup_im_import_related_default));
            
            // Copy zipped database file from raw resources
            LIMEUtilities.copyRAWFile(context.getResources().openRawResource(R.raw.lime), limeDbPath);
            if(limeDbPath.exists()){
                dbServer.importDbRelated(limeDbPath);
            }else {
                hideProgress(settingsView);
                handleError(settingsView, context.getString(R.string.error_import_db), null);
                return false;
            }
            refreshNavigationMenu();
            hideProgress(settingsView);
            return true;

        } catch (Exception e) {
            hideProgress(settingsView);
            handleError(settingsView, context.getString(R.string.error_import_db), e);
            return false;
        } finally {
            if (limeDbPath.exists() && !limeDbPath.delete()) Log.w(TAG, "Cannot delete " + limeDbPath);
        }
    }

    /**
     * Imports a compressed related database file (.limedb).
     * 
     * <p>This method delegates to DBServer.importZippedDbRelated() which handles
     * the unzip operation and database import. File operations are centralized
     * in DBServer to maintain architecture compliance.
     * 
     * @param unit The compressed related database file (.limedb) to import
     * @return true if the words were imported. If not, the user has seen an error.
     */
    public boolean importZippedDbRelated(File unit) {
        DataTask task = begin(R.string.setup_im_import_related);
        if (task == null) return false;
        try {
            return importRelatedFile(unit);
        } finally {
            task.end();
        }
    }

    private boolean importRelatedFile(File unit) {
        try {
            showProgress(settingsView, context.getString(R.string.setup_im_import_related));
            
            dbServer.importZippedDbRelated(unit);
            
            refreshNavigationMenu();
            
            hideProgress(settingsView);
            showToast(settingsView, context.getString(R.string.setup_im_import_complete), android.widget.Toast.LENGTH_LONG);
            return true;

        } catch (Exception e) {
            hideProgress(settingsView);
            handleError(settingsView, context.getString(R.string.error_import_db), e);
            return false;
        } finally {
            deleteImportedCopy(unit);
        }
    }


    /** @return true if the table was imported. If not, the user has seen an error. */
    public boolean importZippedDb(File fileToImport, String tableName, boolean restoreUserRecords) {
        DataTask task = begin(R.string.setup_im_dialog_import_confirm_title);
        if (task == null) return false;
        try {
            return importTableFile(fileToImport, tableName, restoreUserRecords);
        } finally {
            task.end();
        }
    }

    /** Copies the chosen file and imports it, in the background. */
    public void startImport(Uri uri, Supplier<String> name, String tableName, boolean restoreUserRecords,
                            boolean isText, Runnable onSuccess) {
        startImport(() -> copyChosenFile(uri, name.get()), tableName, restoreUserRecords, isText, onSuccess);
    }

    protected void startImport(Supplier<File> source, String tableName, boolean restoreUserRecords,
                               boolean isText, Runnable onSuccess) {
        DataTask task = begin(isText ? R.string.setup_im_import_standard : R.string.setup_im_dialog_import_confirm_title);
        if (task == null) return;
        new Thread(() -> {
            boolean goesOn = false;
            try {
                File file = source.get();
                if (file == null) return;
                if (isText) {
                    importTextFile(task, file, tableName, restoreUserRecords, onSuccess);
                    goesOn = true;
                } else {
                    boolean imported = LIME.DB_TABLE_RELATED.equals(tableName) ? importRelatedFile(file)
                            : importTableFile(file, tableName, restoreUserRecords);
                    if (imported) mainHandler.post(onSuccess);
                }
            } finally {
                if (!goesOn) task.end();
            }
        }).start();
    }

    private boolean importTableFile(File fileToImport, String tableName, boolean restoreUserRecords) {
        try {
            return importZippedTable(fileToImport, tableName, restoreUserRecords);
        } finally {
            deleteImportedCopy(fileToImport);
        }
    }

    private boolean importZippedTable(File fileToImport, String tableName, boolean restoreUserRecords) {
        if ("related".equals(tableName)) {
            try {
                showProgress(settingsView, context.getString(R.string.setup_im_import_related));
                dbServer.importZippedDbRelated(fileToImport);
                searchServer.resetCache();
                showToast(settingsView, context.getString(R.string.setup_im_import_complete), android.widget.Toast.LENGTH_SHORT);
                return true;
            } catch (Exception e) {
                handleError(settingsView, context.getString(R.string.error_import_db), e);
                return false;
            } finally {
                hideProgress(settingsView);
            }
        } else {
            if (!isValidTableName(tableName)) {
                hideProgress(settingsView);
                handleError(settingsView, context.getString(R.string.error_table_name)+": " + tableName, null);
                return false;
            }
            try {
                showProgress(settingsView, context.getString(R.string.setup_im_dialog_import_confirm_title));
                dbServer.importZippedDb(fileToImport, tableName, restoreUserRecords);
                showToast(settingsView, context.getString(R.string.setup_im_import_complete), android.widget.Toast.LENGTH_SHORT);
                return true;
            } catch (Exception e) {
                handleError(settingsView, context.getString(R.string.error_import_db), e);
                return false;
            } finally {
                hideProgress(settingsView);
                searchServer.resetCache();
                refreshNavigationMenu();
                refreshSetupImButtonStates();
            }
        }
    }

    /**
     * Downloads an IM database from the cloud and imports it.
     */
    public void downloadAndImportZippedDb(String tableName, String url, boolean restoreLearning) {
        downloadAndImportZippedDb(tableName, url, restoreLearning, null);
    }

    /**
     * Downloads an IM database from the cloud and imports it.
     * @param onSuccess Optional Runnable posted to the main thread after a successful import.
     */
    public void downloadAndImportZippedDb(String tableName, String url, boolean restoreLearning,
                                          Runnable onSuccess) {
        if (context == null) {
            handleError(settingsView, "Context unavailable for download", null);
            return;
        }

        if (!isNetworkAvailable() || url == null || url.isEmpty()) {
            handleError(settingsView, context.getString(R.string.l3_tab_initial_error), null);
            return;
        }

        DataTask task = begin(R.string.setup_load_download, true);
        if (task == null) return;
        final ExecutorService executor = Executors.newSingleThreadExecutor();
        try {
            executor.submit(() -> {
                try {
                    showProgress(settingsView, context.getString(R.string.setup_load_download));

                    File tempfile = LIMEUtilities.downloadRemoteFile(
                            url,
                            null,
                            context.getCacheDir(),
                            percent -> {
                                if (!task.hasEnded()) updateProgress(settingsView, percent, context.getString(R.string.setup_load_download));
                            },
                            task::hasEnded
                    );

                    final int minFileSizeBytes = 100000;
                    boolean imported;
                    try {
                        if (!task.commit()) return; // The user has cancelled.
                        if (tempfile == null || tempfile.length() < minFileSizeBytes) {
                            hideProgress(settingsView);
                            handleError(settingsView, context.getString(R.string.error_import_db), null);
                            return;
                        }
                        imported = importTableFile(tempfile, tableName, restoreLearning);
                    } finally {
                        if (tempfile != null && !tempfile.delete()) Log.w(TAG, "Cannot delete " + tempfile);
                    }
                    if (imported && onSuccess != null) mainHandler.post(onSuccess);

                } catch (Exception e) {
                    hideProgress(settingsView);
                    handleError(settingsView, context.getString(R.string.error_import_db), e);
                } finally {
                    task.end();
                }
            });
        } finally {
            executor.shutdown();
        }
    }

    /**
     * Updates an installed table of LIME to the one of the download list. The learned words always stay. The switch 還原已學習記錄 is hidden for an
     * installed table, so it has no effect here.
     */
    public void updateTable(String tableName, String url, Runnable onSuccess) {
        downloadAndImportZippedDb(tableName, url, true, onSuccess);
    }

    /** @return true if the default database is in place. If not, the user has seen an error. */
    public boolean restoredToDefault() {
        DataTask task = begin(R.string.setup_progress_reset);
        if (task == null) return false;
        try {
            return reset() == null;
        } finally {
            task.end();
        }
    }

    /** Like {@link #restoredToDefault}, in the background. The page of the database shows the result. */
    public void startReset() {
        run(begin(R.string.setup_progress_reset), () -> {
            String reason = reset();
            return reason == null ? context.getString(R.string.db_status_default_ok)
                    : context.getString(R.string.db_status_restore_fail, reason);
        });
    }

    /** @return null, or why the old database is still in place */
    private String reset() {
        try {
            searchServer.restoredToDefault();
            showToast(settingsView, "Settings reset to defaults", android.widget.Toast.LENGTH_SHORT);
            refreshNavigationMenu();
            return null;
        } catch (Exception e) {
            int message = e instanceof LimeFileException ? ((LimeFileException) e).messageId : R.string.error_restore_failed;
            handleError(settingsView, context.getString(message), e);
            return context.getString(message);
        }
    }

    // ---------------------------------------------------------------- one task at a time

    /** @return true if an import or restore runs. The user has then seen that. */
    public boolean refuseIfBusy() {
        if (!DataTask.isRunning()) return false;
        handleError(settingsView, busyText(), null);
        return true;
    }

    /** The first start of LIME 7 shows no progress, so the user must learn here why it is not possible now. */
    private String busyText() {
        return context.getString(DataTask.isQuiet() ? R.string.error_first_start_running : R.string.error_data_task_running);
    }

    /** @return null if another task runs. The user has then seen that. */
    private DataTask begin(int progress) {
        return begin(progress, false);
    }

    private DataTask begin(int progress, boolean cancellable) {
        DataTask task = DataTask.begin(context.getString(progress), cancellable,
                () -> FirstStartTask.start(context));
        if (task == null) handleError(settingsView, busyText(), null);
        return task;
    }

    private DataTask beginOrThrow(int progress) throws IOException {
        DataTask task = begin(progress);
        if (task == null) throw new IOException(busyText());
        return task;
    }

    /** @param work returns the text for the page of the database, or null */
    private void run(DataTask task, Supplier<String> work) {
        if (task == null) return;
        new Thread(() -> {
            String result = null;
            try {
                result = work.get();
            } finally {
                task.end(result);
            }
        }).start();
    }

    private void refreshNavigationMenu() {
        mainHandler.post(this::loadNavigationMenu);
    }

    private void refreshSetupImButtonStates() {
        loadNavigationMenu();
    }



    public File exportTxtTable(String tableName, File targetFile, Runnable onProgress) {
        try {
            showProgress(settingsView, context.getString(R.string.setup_load_migrate_export));

            // LIME DB 105 IM-load-time fallback: repair a table restored into an already-open,
            // already-current DB (which ensureCurrentDatabase() would not have caught
            // mid-session) before its metadata is read for export. Mirrors iOS
            // SetupImController.exportIMAsText's prologue call.
            dbServer.ensureStandardIMKeyMetadata(tableName);

            List<ImConfig> imConfigList = searchServer.getImAllConfigList(tableName);
            if (onProgress != null) {
                onProgress.run();
            }
            
            final File[] resultFile = {null};
            
            // Use progress listener to get real-time export progress
            dbServer.exportTxtTable(tableName, targetFile, imConfigList, new org.limeime.global.LIMEProgressListener() {
                @Override
                public void onProgress(long percentageDone, long var2, String status) {
                    updateProgress(settingsView, (int) percentageDone, status != null ? status : context.getString(R.string.setup_load_migrate_export));
                }

                @Override
                public void onError(int code, String source) {
                    Log.e(TAG, "The export failed: " + source); // The user gets one message at the end.

                }

                @Override
                public void onPostExecute(boolean success, String status, int code) {
                    if (success) {
                        resultFile[0] = targetFile;
                    }
                    hideProgress(settingsView);
                    if (success) showToast(settingsView, context.getString(R.string.setup_load_export_finish), android.widget.Toast.LENGTH_SHORT);

                }
            });
            
            hideProgress(settingsView);
            return orTellTheUser(resultFile[0]);
        } catch (Exception e) {
            handleError(settingsView, context.getString(R.string.error_export_table), e);
            hideProgress(settingsView);

            return null;
        }
    }

    public File exportZippedDb(String tableName, File targetFile, Runnable onProgress) {
        try {
            showProgress(settingsView, context.getString(R.string.setup_load_migrate_export));
            
            if (targetFile != null && targetFile.exists() && !targetFile.delete()) {
                Log.w(TAG, "exportZippedDb: failed to delete existing target file");
            }

            File result = dbServer.exportZippedDb(tableName, targetFile, onProgress);
            
            hideProgress(settingsView);
            return orTellTheUser(result);
        } catch (Exception e) {
            hideProgress(settingsView);
            handleError(settingsView, context.getString(R.string.error_export_table), e);
            return null;
        }
    }

    public File exportTxtTableRelated(File targetFile, Runnable onProgress) {
        try {
            showProgress(settingsView, context.getString(R.string.setup_load_migrate_export));

            List<ImConfig> imConfigInfo = searchServer.getImAllConfigList(LIME.DB_TABLE_RELATED);
            if (onProgress != null) {
                onProgress.run();
            }
            
            final File[] resultFile = {null};
            
            // Use progress listener to get real-time export progress
            dbServer.exportTxtTable(LIME.DB_TABLE_RELATED, targetFile, imConfigInfo, new org.limeime.global.LIMEProgressListener() {
                @Override
                public void onProgress(long percentageDone, long var2, String status) {
                    updateProgress(settingsView, (int) percentageDone, status != null ? status : "Exporting...");
                }

                @Override
                public void onStatusUpdate(String status) {
                    if (status != null && !status.isEmpty()) {
                        updateProgress(settingsView, 0, status);
                    }
                }

                @Override
                public void onError(int code, String source) {
                    Log.e(TAG, "The export failed: " + source); // The user gets one message at the end.
                }

                @Override
                public void onPostExecute(boolean success, String status, int code) {
                    if (success) {
                        resultFile[0] = targetFile;
                    }

                    hideProgress(settingsView);
                    if (success)
                        showToast(settingsView, "Export complete", android.widget.Toast.LENGTH_SHORT);
                }
            });
            
            hideProgress(settingsView);
            return orTellTheUser(resultFile[0]);
        } catch (Exception e) {
            handleError(settingsView, context.getString(R.string.error_export_table), e);
            hideProgress(settingsView);

            return null;
        }
    }

    public File exportZippedDbRelated(File targetFile, Runnable onProgress) {
        try {
            showProgress(settingsView, context.getString(R.string.setup_load_migrate_export));
            
            if (targetFile != null && targetFile.exists() && !targetFile.delete()) {
                Log.w(TAG, "exportRelatedZippedDb: failed to delete existing target file");
            }

            
            File result = dbServer.exportZippedDbRelated(targetFile, onProgress);
            
            hideProgress(settingsView);

            return orTellTheUser(result);
        } catch (Exception e) {
            handleError(settingsView, context.getString(R.string.error_export_table), e);
            hideProgress(settingsView);
            return null;
        }
    }

    private File orTellTheUser(File exported) {
        if (exported == null) handleError(settingsView, context.getString(R.string.error_export_table), null);
        return exported;
    }

    /**
     * Imports a text file into an IM table with optional user record restore.
     */
    public void importTxtTable(File file, String tableName, boolean restoreUserRecords) {
        importTxtTable(file, tableName, restoreUserRecords, null);
    }

    /**
     * Imports a text file into an IM table with optional user record restore.
     * @param onSuccess Optional Runnable posted to the main thread after a successful import.
     */
    public void importTxtTable(File file, String tableName, boolean restoreUserRecords,
                               Runnable onSuccess) {
        DataTask task = begin(R.string.setup_im_import_standard);
        if (task != null) importTextFile(task, file, tableName, restoreUserRecords, onSuccess);
    }

    /** The import goes on in its own thread, which ends the task. */
    private void importTextFile(DataTask task, File file, String tableName, boolean restoreUserRecords,
                                Runnable onSuccess) {
        try {
            if (!searchServer.isValidTableName(tableName)) {
                task.end();
                handleError(settingsView, context.getString(R.string.error_table_name) + ": " + tableName, null);
                return;
            }
            showProgress(settingsView, context.getString(R.string.setup_im_import_standard));
            if (!restoreUserRecords && !LIME.DB_TABLE_RELATED.equals(tableName)) {
                // They do not come back now, but the user can still get them with a later import.
                searchServer.backupUserRecords(tableName);
            }

            dbServer.importTxtTable(file, tableName, restoreUserRecords, new org.limeime.global.LIMEProgressListener() {
                @Override
                public void onProgress(long percentageDone, long var2, String status) {
                    updateProgress(settingsView, (int) percentageDone, status != null ? status : "");
                }

                @Override
                public void onStatusUpdate(String status) {
                    if (status != null && !status.isEmpty()) {
                        updateProgress(settingsView, 0, status);
                    }
                }

                @Override
                public void onError(int code, String source) {
                    deleteImportedCopy(file); // LIME does not read it any more.
                    task.end();
                    hideProgress(settingsView);
                    if (source != null && !source.isEmpty()) {
                        handleError(settingsView, source, null);
                    }
                }

                @Override
                public void onPostExecute(boolean success, String status, int code) {
                    deleteImportedCopy(file);
                    task.end();
                    if (success) searchServer.resetCache();

                    if (success) updateProgress(settingsView, 100, context.getString(R.string.setup_im_import_complete));
                    hideProgress(settingsView);
                    refreshSetupImButtonStates();
                    refreshNavigationMenu();
                    if (success && onSuccess != null) mainHandler.post(onSuccess);
                }
            });
        } catch (Exception e) {
            task.end();
            hideProgress(settingsView);
            handleError(settingsView, context.getString(R.string.error_import_db), e);
        }
    }


    private boolean isNetworkAvailable() {
        ConnectivityManager connectivityManager = (ConnectivityManager) context.getSystemService(Context.CONNECTIVITY_SERVICE);
        if (connectivityManager == null) {
            return false;
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            Network network = connectivityManager.getActiveNetwork();
            if (network == null) return false;
            NetworkCapabilities capabilities = connectivityManager.getNetworkCapabilities(network);
            return capabilities != null && (
                    capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                            capabilities.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) ||
                            capabilities.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
            );
        } else {
            @SuppressWarnings("deprecation")
            NetworkInfo activeNetworkInfo = connectivityManager.getActiveNetworkInfo();
            if (activeNetworkInfo != null) {
                @SuppressWarnings("deprecation")
                boolean isConnected = activeNetworkInfo.isConnected();
                return isConnected;
            }
            return false;
        }
    }

}


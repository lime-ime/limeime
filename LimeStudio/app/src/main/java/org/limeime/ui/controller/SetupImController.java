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
import org.limeime.R;

import org.limeime.ui.dialog.ImportDialog;

import java.io.File;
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
        if (isZippedImportFile(fileToImport.getName())) {
            importZippedDb(fileToImport, tableName, restoreUserRecords);
        } else {
            importTxtTable(fileToImport, tableName, restoreUserRecords);
        }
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
        try {
            showProgress(settingsView, "Backing up database...");
            dbServer.backupDatabase(uri);
            hideProgress(settingsView);
        } catch (Exception e) {
            handleError(settingsView, "Failed to backup database", e);
            throw e;
        }
    }

    /**
     * Performs a complete restore of the database from the specified URI.
     * This includes restoring all IM tables, related phrases, and shared preferences.
     * 
     * @param uri The URI of the backup file to restore from
     */
    public void performRestore(Uri uri) throws Exception {
        try {
            showProgress(settingsView, "Restoring database...");
            dbServer.restoreDatabase(uri);
            hideProgress(settingsView);

            // Refresh the menu and UI after restore
            refreshNavigationMenu();
            refreshSetupImButtonStates();
        } catch (Exception e) {
            handleError(settingsView, e.getMessage() != null ? e.getMessage() : context.getString(R.string.error_restore_failed), e);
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
        try {
            showProgress(settingsView, context.getString(R.string.setup_im_import_related_default));
            
            File limeDbPath = new File(context.getCacheDir(), LIME.DATABASE_NAME);
            // Copy zipped database file from raw resources
            LIMEUtilities.copyRAWFile(context.getResources().openRawResource(R.raw.lime), limeDbPath);
            if(limeDbPath.exists()){
                dbServer.importDbRelated(limeDbPath);
                limeDbPath.deleteOnExit();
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
        }
    }


    /** @return true if the table was imported. If not, the user has seen an error. */
    public boolean importZippedDb(File fileToImport, String tableName, boolean restoreUserRecords) {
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
                if (restoreUserRecords && countRecords(tableName) > 0) {
                    try {
                        searchServer.backupUserRecords(tableName);
                    } catch (Exception e) {
                        handleError(settingsView,context.getString(R.string.error_backup_user_records),e);
                    }
                }
                dbServer.importZippedDb(fileToImport, tableName);
                searchServer.resetCache();
                if (restoreUserRecords) {
                    try {
                        if (searchServer.checkBackupTable(tableName)) {
                            searchServer.restoreUserRecords(tableName);
                        }
                    } catch (Exception e) {
                        handleError(settingsView, context.getString(R.string.error_backup_user_records), e);
                    }
                }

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

        final ExecutorService executor = Executors.newSingleThreadExecutor();
        try {
            executor.submit(() -> {
                try {
                    showProgress(settingsView, context.getString(R.string.setup_load_download));

                    File tempfile = LIMEUtilities.downloadRemoteFile(
                            url,
                            null,
                            context.getCacheDir(),
                            percent -> updateProgress(settingsView, percent, context.getString(R.string.setup_load_download)),
                            null
                    );

                    final int minFileSizeBytes = 100000;
                    if (tempfile == null || tempfile.length() < minFileSizeBytes) {
                        hideProgress(settingsView);
                        handleError(settingsView, context.getString(R.string.error_import_db), null);
                        return;
                    }

                    boolean imported = importZippedDb(tempfile, tableName, restoreLearning);
                    if (imported && onSuccess != null) mainHandler.post(onSuccess);

                } catch (Exception e) {
                    hideProgress(settingsView);
                    handleError(settingsView, context.getString(R.string.error_import_db), e);
                }
            });
        } finally {
            executor.shutdown();
        }
    }

    public void restoredToDefault() {
        try {
            searchServer.restoredToDefault();
            showToast(settingsView, "Settings reset to defaults", android.widget.Toast.LENGTH_SHORT);
            refreshNavigationMenu();
        } catch (Exception e) {
            handleError(settingsView, context.getString(R.string.error_restore_failed), e);
        }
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
                    hideProgress(settingsView);
                    if (settingsView != null && source != null && !source.isEmpty()) {
                        settingsView.onError(source);
                    }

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
            
            return resultFile[0];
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
            return result;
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
                    hideProgress(settingsView);
                    if (settingsView != null && source != null && !source.isEmpty()) {
                        settingsView.onError(source);
                    }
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
            
            return resultFile[0];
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

            return result;
        } catch (Exception e) {
            handleError(settingsView, context.getString(R.string.error_export_table), e);
            hideProgress(settingsView);
            return null;
        }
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
        if (!searchServer.isValidTableName(tableName)) {
            handleError(settingsView, context.getString(R.string.error_table_name) + ": " + tableName, null);
            return;
        }

        try {
            showProgress(settingsView, context.getString(R.string.setup_im_import_standard));
            try {
                searchServer.backupUserRecords(tableName);
            } catch (Exception e) {
                handleError(settingsView, context.getString(R.string.error_backup_user_records), e);
            }

            dbServer.importTxtTable(file.getAbsolutePath(), tableName, new org.limeime.global.LIMEProgressListener() {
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
                    hideProgress(settingsView);
                    if (source != null && !source.isEmpty()) {
                        handleError(settingsView, source, null);
                    }
                }

                @Override
                public void onPostExecute(boolean success, String status, int code) {
                    if (success) searchServer.resetCache();

                    if (success) updateProgress(settingsView, 100, context.getString(R.string.setup_im_import_complete));
                    hideProgress(settingsView);

                    if (restoreUserRecords && success) {
                        if (searchServer.checkBackupTable(tableName)) {
                            showProgress(settingsView, context.getString(R.string.setup_im_restore_learning_data));
                            searchServer.restoreUserRecords(tableName);
                            hideProgress(settingsView);
                        }
                    }
                    refreshSetupImButtonStates();
                    refreshNavigationMenu();
                    if (success && onSuccess != null) mainHandler.post(onSuccess);
                }
            });
        } catch (Exception e) {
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


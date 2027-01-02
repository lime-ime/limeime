package org.limeime.ui.controller;

import android.os.Looper;
import android.util.Log;

import org.limeime.DBServer;
import org.limeime.data.ImConfig;
import org.limeime.data.Keyboard;
import org.limeime.ui.view.ManageImView;
import org.limeime.ui.view.ManageRelatedView;
import org.limeime.SearchServer;
import org.limeime.data.Record;
import org.limeime.data.Related;
import org.limeime.global.LIME;

import java.util.Arrays;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.function.BooleanSupplier;
import java.util.function.Consumer;

/**
 * Controller for IM-related operations.
 * 
 * <p>This controller handles:
 * <ul>
 *   <li>IM setup operations (button states, IM info)</li>
 *   <li>IM file operations (import/export IM databases, backup/restore)</li>
 *   <li>Record CRUD operations (ManageIm)</li>
 *   <li>Related phrase CRUD operations (ManageRelated)</li>
 *   <li>Search and filter logic</li>
 * </ul>
 */
public class ManageImController extends BaseController {
    private static final boolean DEBUG = false;
    private static final String TAG = "ManageImController";
    
    private final SearchServer searchServer;

    // Executor used for asynchronous controller operations
    private final ExecutorService executor = Executors.newSingleThreadExecutor();
    
    private ManageImView manageImView;
    private ManageRelatedView manageRelatedView;
    
    /**
     * Creates a new ManageImController.
     * 
     * @param searchServer The SearchServer instance for database operations
     */
    public ManageImController(SearchServer searchServer) {
        this.searchServer = searchServer;
    }


    
    /**
     * Sets the ManageIm view for this controller.
     * 
     * @param view The ManageImView implementation
     */
    public void setManageImView(ManageImView view) {
        this.manageImView = view;
    }
    
    /**
     * Sets the ManageRelated view for this controller.
     * 
     * @param view The ManageRelatedView implementation
     */
    public void setManageRelatedView(ManageRelatedView view) {
        this.manageRelatedView = view;
    }

    /**
     * Loads records asynchronously using the controller's executor. The view's
     * callback methods are used for progress and results; the view implementations
     * are expected to marshal UI updates to the main thread as needed.
        *
        * @param table the database table name to query
        * @param query the search query string (word or code depending on searchByCode)
        * @param searchByCode true to search by code, false to search by word
        * @param offset pagination offset
        * @param limit pagination limit (max number of records to return)
     */
    public void loadRecordsAsync(final String table, final String query, final boolean searchByCode, final int offset, final int limit) {
        if (searchServer == null) {
            // Validation errors are synchronous - log and report immediately
            if(DEBUG) Log.e(TAG, "SearchServer not initialized");
            if (manageImView != null) {
                manageImView.onError("SearchServer not initialized");
            }
            return;
        }
        if (!searchServer.isValidTableName(table)) {
            // Validation errors are synchronous - log and report immediately
            if(DEBUG) android.util.Log.e(TAG, "Invalid table name: " + table);
            if (manageImView != null) {
                manageImView.onError("Invalid table name: " + table);
            }
            return;
        }
        // Run the operation in a background executor thread
        executor.submit(() -> {
            try {

                // Diagnostic logging
                if(DEBUG)
                    android.util.Log.i(TAG, "loadRecordsAsync(): table=" + table + ", query=" + query + ", searchByCode=" + searchByCode + ", offset=" + offset + ", limit=" + limit);

                List<Record> records = searchServer.getRecords(table, query, searchByCode, limit, offset);
                int count = searchServer.countRecordsByWordOrCode(table, query, searchByCode);

                if(DEBUG)  Log.i(TAG, "loadRecordsAsync(): result size=" + (records == null ? "null" : records.size()) + ", count=" + count);

                if (manageImView != null) {
                    // Post UI updates to main thread
                    mainHandler.post(() -> {
                        manageImView.updateRecordCount(count);
                        manageImView.displayRecords(records);
                    });
                }
            } catch (Exception e) {
                handleError(manageImView, "Failed to load records async: " + e.getMessage(), e);
            }
        });
    }
    
    /**
     * Adds a new record.
     * 
     * @param table The table name
     * @param code The code
     * @param word The word
     * @param score The score of a new row, or -1 for 1. After the first start of LIME 7, a row that exists does not change.
     * @return true if the word is saved
     */
    public boolean addRecord(String table, String code, String word, int score) {
        if (!searchServer.isValidTableName(table)) {
            handleError(manageImView, "Invalid table name: " + table, null);
            return false;
        }
        
        try {
            searchServer.addOrUpdateMappingRecord(table, code, word, score);
            // It cannot save the word while another task uses the database.
            boolean saved = searchServer.hasRecord(table, code, word);
            if (!saved) reportUnchangedRecord();
            searchServer.initialCache();

            if (manageImView != null) {
                manageImView.refreshRecordList();
            }
            return saved;
        } catch (Exception e) {
            handleError(manageImView, "Failed to add record: " + e.getMessage(), e);
            return false;
        }
    }

    
    /** The row of a word, found in the same way as {@link #SAME_RELATED}. */
    private static String sameRecord(String table) {
        return LIME.DB_COLUMN_ID + " = (SELECT " + LIME.DB_COLUMN_ID + " FROM " + table + " WHERE coalesce("
                + LIME.DB_COLUMN_CODE + ", '') = ? AND coalesce(" + LIME.DB_COLUMN_WORD + ", '') = ? ORDER BY "
                + LIME.DB_COLUMN_ID + " = ? DESC LIMIT 1)";
    }

    private static String[] wordAndId(Record old) {
        return new String[]{old.getCodeorig() == null ? "" : old.getCodeorig(), old.getWord() == null ? "" : old.getWord(), old.getId()};
    }

    private void reportUnchangedRecord() {
        Log.e(TAG, "The record is not saved");
        if (manageImView != null) manageImView.onUnchanged();
    }

    /**
     * Updates an existing record.
     * 
     * @param table The table name
     * @param old The record as the page shows it
     * @param code The new code
     * @param word The new word
     */
    public void updateRecord(String table, Record old, String code, String word) {
        if (!searchServer.isValidTableName(table)) {
            handleError(manageImView, "Invalid table name: " + table, null);
            return;
        }
        
        try {
            android.content.ContentValues cv = new android.content.ContentValues();
            cv.put(LIME.DB_COLUMN_CODE, code);
            cv.put(LIME.DB_COLUMN_WORD, word);
            String[] before = wordAndId(old);
            if (searchServer.updateRecord(table, cv, sameRecord(table), before) <= 0) reportUnchangedRecord();
            else if (!code.equals(before[0]) || !word.equals(before[1])) {
                notInMainThread(() -> searchServer.movePicks(table, before[0], before[1], code, word), moved -> {
                    searchServer.initialCache();
                    if (manageImView != null) manageImView.refreshRecordList();
                });
                return;
            }
            searchServer.initialCache();

            if (manageImView != null) {
                manageImView.refreshRecordList();
            }
        } catch (Exception e) {
            handleError(manageImView, "Failed to update record: " + e.getMessage(), e);
        }
    }

    
    /**
     * Deletes a record.
     * 
     * @param table The table name
     * @param old The record as the page shows it
     */
    public void deleteRecord(String table, Record old) {
        if (!searchServer.isValidTableName(table)) {
            handleError(manageImView, "Invalid table name: " + table, null);
            return;
        }
        
        try {
            if (searchServer.deleteRecord(table, sameRecord(table), wordAndId(old)) <= 0) reportUnchangedRecord();
            searchServer.initialCache();

            if (manageImView != null) {
                manageImView.refreshRecordList();
            }
        } catch (Exception e) {
            handleError(manageImView, "Failed to delete record: " + e.getMessage(), e);
        }
    }
    
    /**
     * lime-core needs up to some tenths of a second to move uses, so the main thread must not wait for it. The page then reads its list after
     * the move, because it uses the same thread. Another thread does the work itself.
     *
     * @param after gets the result, in the main thread if the call came from there
     */
    private void notInMainThread(BooleanSupplier work, Consumer<Boolean> after) {
        if (Looper.myLooper() != Looper.getMainLooper()) {
            after.accept(work.getAsBoolean());
            return;
        }
        executor.execute(() -> {
            boolean done = false;
            try {
                done = work.getAsBoolean();
            } catch (RuntimeException e) {
                Log.e(TAG, "The uses are not moved", e);
            }
            boolean result = done;
            mainHandler.post(() -> after.accept(result));
        });
    }

    // ========== Related Phrase Operations ==========

    /**
     * The row of a pair. A restore, a reset or the first start of LIME 7 can give its number to another pair while the page is open,
     * so the words decide. The number only selects one of two rows with the same words.
     */
    private static final String SAME_WORDS = "coalesce(" + LIME.DB_RELATED_COLUMN_PWORD + ", '') = ? AND coalesce("
            + LIME.DB_RELATED_COLUMN_CWORD + ", '') = ?";
    private static final String SAME_RELATED = LIME.DB_COLUMN_ID + " = (SELECT " + LIME.DB_COLUMN_ID + " FROM "
            + LIME.DB_TABLE_RELATED + " WHERE " + SAME_WORDS + " ORDER BY " + LIME.DB_COLUMN_ID + " = ? DESC LIMIT 1)";

    private static String[] wordsAndId(Related old) {
        return new String[]{old.getPword() == null ? "" : old.getPword(), old.getCword() == null ? "" : old.getCword(), old.getId()};
    }

    private void reportUnchangedRelated() {
        Log.e(TAG, "The related phrase is not saved");
        if (manageRelatedView != null) manageRelatedView.onUnchanged();
    }
    
    /**
     * Loads related phrases.
     * 
     * @param pWord The parent word (null for all)
     * @param offset The offset for pagination
     * @param limit The limit for pagination
     */
    public void loadRelatedPhrases(String pWord, int offset, int limit) {
        try {

            List<Related> phrases = searchServer.searchRelatedForManagement(pWord, limit, offset);
            int count = searchServer.countRelatedForManagement(pWord);
            
            if (manageRelatedView != null) {
                manageRelatedView.updatePhraseCount(count);
                manageRelatedView.displayRelatedPhrases(phrases);
            }
        } catch (Exception e) {
            handleError(manageRelatedView, "Failed to load related phrases: " + e.getMessage(), e);
        }
    }
    
    /**
     * Adds a related phrase. If the pair is there already, the higher score stays.
     * 
     * @param pWord The parent word
     * @param cWord The child word
     * @param score The score
     * @return true if the pair is saved
     */
    public boolean addRelatedPhrase(String pWord, String cWord, int score) {
        try {
            long result = 0;
            android.content.ContentValues cv = new android.content.ContentValues();
            cv.put(LIME.DB_RELATED_COLUMN_PWORD, pWord);
            cv.put(LIME.DB_RELATED_COLUMN_CWORD, cWord);
            cv.put(LIME.DB_RELATED_COLUMN_USERSCORE, score);
            boolean inCore = searchServer.keepsPairsInCore();
            if (inCore) {
                // lime-core only, below
            } else if (searchServer.hasRelated(pWord, cWord)) {
                // With 0 it would still count as one of our pairs, and a newer table of LIME could remove it.
                score = Math.max(score, 1);
                cv.put(LIME.DB_RELATED_COLUMN_USERSCORE, score);
                result = searchServer.updateRecord(LIME.DB_TABLE_RELATED, cv, LIME.DB_RELATED_COLUMN_PWORD + " = ? AND "
                        + LIME.DB_RELATED_COLUMN_CWORD + " = ? AND " + LIME.DB_RELATED_COLUMN_USERSCORE + " < ?",
                        new String[]{pWord, cWord, String.valueOf(score)});
            } else {
                result = searchServer.addRecord(LIME.DB_TABLE_RELATED, cv);
            }
            // Asked again after the write: the first start can have read `related` before it.
            if (inCore || searchServer.keepsPairsInCore()) result = searchServer.addPair(pWord, cWord) ? 0 : -1;
            if (result == -1) reportUnchangedRelated();
            
            if (manageRelatedView != null) {
                manageRelatedView.refreshPhraseList();
            }
            return result != -1;
        } catch (Exception e) {
            handleError(manageRelatedView, "Failed to add related phrase: " + e.getMessage(), e);
            return false;
        }
    }
    
    /**
     * Updates a related phrase.
     * 
     * @param old The phrase as the page shows it
     * @param pWord The new parent word
     * @param cWord The new child word
     */
    public void updateRelatedPhrase(Related old, String pWord, String cWord) {
        try {
            android.content.ContentValues cv = new android.content.ContentValues();
            cv.put(LIME.DB_RELATED_COLUMN_PWORD, pWord);
            cv.put(LIME.DB_RELATED_COLUMN_CWORD, cWord);
            boolean changed = false;
            boolean inCore = searchServer.keepsPairsInCore();
            if (!inCore) changed = searchServer.updateRecord(LIME.DB_TABLE_RELATED, cv, SAME_RELATED, wordsAndId(old)) > 0;
            // Asked again after the write, as for a new pair
            if (inCore || (changed && searchServer.keepsPairsInCore())) {
                String first = old.getPword(), second = old.getCword();
                if (!pWord.equals(first) || !cWord.equals(second)) {
                    notInMainThread(() -> searchServer.movePair(first, second, pWord, cWord), moved -> {
                        if (!moved) reportUnchangedRelated();
                        if (manageRelatedView != null) manageRelatedView.refreshPhraseList();
                    });
                    return;
                }
                changed = searchServer.addPair(pWord, cWord);
            }
            if (!changed) reportUnchangedRelated();
            
            if (manageRelatedView != null) {
                manageRelatedView.refreshPhraseList();
            }
        } catch (Exception e) {
            handleError(manageRelatedView, "Failed to update related phrase: " + e.getMessage(), e);
        }
    }
    
    /**
     * Deletes a related phrase. The supplied database has some pairs twice, and the second one would still be suggested.
     * 
     * @param old The phrase as the page shows it
     */
    public void deleteRelatedPhrase(Related old) {
        try {
            boolean inCore = searchServer.keepsPairsInCore();
            boolean changed = !inCore && searchServer.deleteRecord(LIME.DB_TABLE_RELATED, SAME_WORDS, Arrays.copyOf(wordsAndId(old), 2)) > 0;
            // Asked again after the delete, as for a new pair
            if (inCore || (changed && searchServer.keepsPairsInCore())) changed = searchServer.removePair(old.getPword(), old.getCword());
            if (!changed) reportUnchangedRelated();
            
            if (manageRelatedView != null) {
                manageRelatedView.refreshPhraseList();
            }
        } catch (Exception e) {
            handleError(manageRelatedView, "Failed to delete related phrase: " + e.getMessage(), e);
        }
    }
    
    /**
     * Returns the list of IMs.
     *
     * @return a non-null list of `Im` objects; may be empty when the server is uninitialized
     */
    public List<ImConfig> getImConfigFullNameList() {
        // Return empty list if server is not initialized (e.g., in test mode)
        if (searchServer == null) {
            return new java.util.ArrayList<>();
        }
        List<ImConfig> result = searchServer.getImConfigList(null, LIME.IM_FULL_NAME);
        return result != null ? result : new java.util.ArrayList<>();
    }

    /**
     * Removes an input method.
     *
     * @param keepLearned If true, the learned words are saved for the next import of this table.
     * @return false if they cannot be saved or removed. Then nothing is removed.
     */
    public boolean removeTable(String table, boolean keepLearned) {
        try {
            if (keepLearned) searchServer.backupUserRecords(table);
            else searchServer.clearWithoutLearned(table);
        } catch (RuntimeException e) {
            Log.e(TAG, "Failed to save or to remove the learned words of " + table, e);
            return false;
        }
        if (keepLearned) searchServer.clearTable(table);
        searchServer.resetImConfig(table);
        return true;
    }

    /**
     * Returns the record count for a table.
     *
     * @param tableName the table to count records for
     * @return the number of records in the table, or 0 if the server is not initialized
     */
    public int countRecords(String tableName) {
        // Return 0 if server is not initialized (e.g., in test mode)
        if (searchServer == null) {
            return 0;
        }
        return searchServer.countRecords(tableName);
    }


    /**
     * Returns a list of available keyboards.
     *
     * @return a non-null list of `Keyboard` objects; may be empty
     */
    public List<Keyboard> getKeyboardList() {
        List<Keyboard> keyboards = searchServer.getKeyboard();
        return keyboards != null ? keyboards : new java.util.ArrayList<>();
    }

    /**
     * Returns the currently configured keyboard for an IM table, or null
     * when the IM has no `keyboard` kv row or the referenced keyboard code
     * is not registered. Used by the Settings UI to display the IM's actual
     * current keyboard description (was previously showing the IM's full
     * name by mistake).
     *
     * @param table the IM table / code (e.g. "pinyin", "dayi")
     * @return the matching `Keyboard`, or null
     */
    public Keyboard getCurrentKeyboard(String table) {
        if (searchServer == null || table == null || table.isEmpty()) return null;
        // The im row that holds the keyboard mapping has title='keyboard'; the
        // keyboard CODE is in the `keyboard` column (the `desc` column carries
        // the human-readable name like "LIME+數字列鍵盤"). `getImConfig` returns
        // the `desc` column, which would resolve to nothing — read the row
        // directly via getImConfigList so we can pick up the `keyboard` column.
        List<ImConfig> rows = searchServer.getImConfigList(table, LIME.DB_IM_COLUMN_KEYBOARD);
        if (rows == null || rows.isEmpty()) return null;
        String kbCode = rows.get(0).getKeyboard();
        if (kbCode == null || kbCode.isEmpty()) return null;
        return searchServer.getKeyboardConfig(kbCode);
    }

    /**
     * Sets the keyboard for an IM table.
     *
     * @param table the IM table name
     * @param keyboard the `Keyboard` to set for the table
     */
    public void setIMKeyboard(String table, Keyboard keyboard) {
        try {
            searchServer.setIMKeyboard(table, keyboard);
            if (manageImView != null) {
                // Signal completion and refresh the list so UI shows latest data
                manageImView.refreshRecordList();
                if(DEBUG) android.util.Log.i(TAG, "setIMKeyboard(): updated keyboard for table=" + table);
            }
        } catch (Exception e) {
            handleError(manageImView, "Failed to set keyboard", e);
        }
    }

    /**
     * Updates user-editable IM metadata in the shared `im` table.
     *
     * <p>Mirrors the iOS ManageImController path: display name is stored as
     * {@code title='name'} and version as {@code title='version'} for the IM code.
     *
     * @param table the IM table / code
     * @param name the display name; must not be blank
     * @param version the version label; blank is allowed
     * @return true when values were persisted, false when validation or storage failed
     */
    public boolean updateIMMetadata(String table, String name, String version) {
        String trimmedTable = table == null ? "" : table.trim();
        String trimmedName = name == null ? "" : name.trim();
        String trimmedVersion = version == null ? "" : version.trim();
        if (trimmedTable.isEmpty() || trimmedName.isEmpty()) {
            return false;
        }

        try {
            return updateIMMetadataField(trimmedTable, "name", trimmedName)
                    && updateIMMetadataField(trimmedTable, "version", trimmedVersion);
        } catch (Exception e) {
            handleError(manageImView, "Failed to update IM metadata: " + e.getMessage(), e);
            return false;
        }
    }

    /**
     * Updates one editable IM metadata field.
     *
     * @param table the IM table / code
     * @param field either {@code name}, {@code version}, or {@code limeendkey}
     * @param value the value to store; blank is allowed for version and limeendkey
     * @return true when the value was persisted
     */
    public boolean updateIMMetadataField(String table, String field, String value) {
        String trimmedTable = table == null ? "" : table.trim();
        String trimmedField = field == null ? "" : field.trim();
        String trimmedValue = value == null ? "" : value.trim();
        if (trimmedTable.isEmpty()) return false;
        if (!"name".equals(trimmedField)
                && !"version".equals(trimmedField)
                && !LIME.IM_LIME_ENDKEY.equals(trimmedField)) return false;
        if ("name".equals(trimmedField) && trimmedValue.isEmpty()) return false;

        try {
            DBServer dbServer = DBServer.getInstance();
            if (dbServer != null) {
                dbServer.setImConfig(trimmedTable, trimmedField, trimmedValue);
            } else if (searchServer != null) {
                searchServer.setImConfig(trimmedTable, trimmedField, trimmedValue);
            } else {
                return false;
            }
            if (searchServer != null) {
                searchServer.initialCache();
            }
            return true;
        } catch (Exception e) {
            handleError(manageImView, "Failed to update IM metadata field: " + e.getMessage(), e);
            return false;
        }
    }

    /**
     * Sets the enabled/disabled state of an IM entry in the `im` table.
     *
     * <p>Updates the {@code disable} column for the row with the given id.
     * The change is in-memory on the ImConfig object at call-site; this method
     * persists it to the database so the state survives restarts.
     *
     * @param id      the {@code _id} of the IM row to update
     * @param enabled {@code true} to enable (disable=false), {@code false} to disable
     */
    public void setImEnabled(int id, boolean enabled) {
        if (searchServer == null) {
            if (DEBUG) Log.e(TAG, "SearchServer not initialized");
            return;
        }
        executor.submit(() -> {
            try {
                android.content.ContentValues cv = new android.content.ContentValues();
                cv.put(LIME.DB_IM_COLUMN_DISABLE, String.valueOf(!enabled));
                searchServer.updateRecord(LIME.DB_TABLE_IM, cv,
                        LIME.DB_IM_COLUMN_ID + " = ?",
                        new String[]{String.valueOf(id)});
                if (DEBUG) Log.i(TAG, "setImEnabled(): id=" + id + ", enabled=" + enabled);
            } catch (Exception e) {
                handleError(manageImView, "Failed to set IM enabled: " + e.getMessage(), e);
            }
        });
    }

    /**
     * Exposes the SearchServer instance for callers that need to run background tasks.
     *
     * @return the `SearchServer` used by this controller; may be null in tests
     */
    public SearchServer getSearchServer() {
        return this.searchServer;
    }








}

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

import android.content.ContentValues;
import android.content.Context;
import android.content.Intent;
import android.os.Looper;
import android.os.RemoteException;
import android.util.Log;
import android.util.Pair;
import android.widget.Toast;

import org.limeime.data.ImConfig;
import org.limeime.data.Keyboard;
import org.limeime.core.LimeLd;
import org.limeime.core.LimePhrases;
import org.limeime.data.Mapping;
import org.limeime.data.Record;
import org.limeime.data.Related;
import org.limeime.global.LIME;
import org.limeime.global.LIMEPreferenceManager;
import org.limeime.global.LIMEUtilities;
import org.limeime.limedb.LimeDB;
import org.limeime.ui.LIMESettings;

import androidx.annotation.Nullable;

import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.IdentityHashMap;
import java.util.LinkedList;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.Stack;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.FutureTask;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;

/**
 * SearchServer is the central engine for handling input method queries and candidate suggestions.
 * <p>
 * It acts as an intermediary between the IME service and the database {@link LimeDB}, providing:
 * <ul>
 *     <li>Efficient database querying for character mapping and phrase retrieval.</li>
 *     <li>Multi-level caching mechanics (code, English words, emojis) to optimize performance.</li>
 *     <li>Runtime suggestion generation for dynamic phrase building.</li>
 *     <li>Handling of different keyboard types (phonetic, physical) and their mapping logic.</li>
 *     <li>Support for related phrase lookups and Han character conversion.</li>
 * </ul>
 */
public class SearchServer {

    private static final boolean DEBUG = false;
    private static final String TAG = "SearchServer";
    private static LimeDB dbadapter = null;
    

    //Jeremy '12,5,1 shared single LIMEDB object
    //Jeremy '12,4,6 Combine updatedb and quierydb into db,
    //Jeremy '12,4,7 move db open/close back to LimeDB

    private static List<Mapping> scorelist = Collections.synchronizedList(new ArrayList<>());

    //Jeremy '15,6,21
    private static int maxCodeLength = 4;

    private static boolean mResetCache;

    private static List<List<Mapping>> LDPhraseListArray = null;
    private static List<Mapping> LDPhraseList = null;

    private static String tablename = "";

    private LIMEPreferenceManager mLIMEPref;
    /** The present field is private, see {@link #setPrivateField}. */
    private volatile boolean privateField;

    private static boolean isPhysicalKeyboardPressed; // Sync to LIMEService and LIMEDB
    //Jeremy '11,6,10
    private static boolean hasNumberMapping;
    private static boolean hasSymbolMapping;

    //Jeremy '11,6,6
    private final Map<String, String> selKeyMap = new ConcurrentHashMap<>();

    private static ConcurrentHashMap<String, List<Mapping>> engcache = null;
    private static ConcurrentHashMap<String, List<Mapping>> emojicache = null;
    // Related-phrase cache (closes the 2015 TODO), keyed "I|word" / "F|word" per
    // two-stage fetch; invalidated on related learning — mirrors iOS relatedCache.
    private static ConcurrentHashMap<String, List<Mapping>> relatedcache = null;
    private static volatile List<List<String>> emojiCategoryPagesCache = null;
    private static ConcurrentHashMap<String, String> keynamecache = null;

    private final Context mContext;

    // deprecated and using exact match stack to get real code length now. Jerey '15,6,2
    //private static List<Pair<Integer, Integer>> codeLengthMap = new LinkedList<>();

    /**
     * Constructs a new SearchServer instance.
     *
     * @param context The application context, used for database access and preference loading.
     */
    public SearchServer(Context context) {


        this.mContext = context;

        // Handle null context gracefully (e.g., in tests) by using a dummy context
        // This prevents NullPointerException during object construction
        if (mContext != null) {
            mLIMEPref = new LIMEPreferenceManager(mContext.getApplicationContext());
            if (dbadapter == null) {
                dbadapter = new LimeDB(mContext);
            } else {
                dbadapter.openDBConnection(false);
            }
        } else {
            // For null context (test scenarios), create a minimal preference manager
            // This allows the object to be constructed without crashing
            mLIMEPref = null; // Will be handled by null checks in methods that use it
        }
        initialCache();
        if (dbadapter != null) {
            preloadEmojiCategoryPages();
        }


    }

    /**
     * Signals whether the cache should be reset on the next operation.
     *
     * @param resetCache true to trigger a cache reset.
     */
    public static void resetCache(boolean resetCache) {
        mResetCache = resetCache;
        if (resetCache) {
            emojiCategoryPagesCache = null;
        }
    }

    /**
     * Converts a string using the Han character conversion settings (e.g., Traditional to Simplified).
     *
     * @param input The input string to convert.
     * @return The converted string.
     */
    public String hanConvert(String input) {
        return dbadapter.hanConvert(input, mLIMEPref.getHanCovertOption());
    }

    /**
     * Gets the current database table name.
     *
     * @return The name of the current table.
     */
    public String getTablename() {
        return tablename;
    }

    /**
     * Sets the current active database table (IME method).
     * <p>
     * This updates the database adapter.
     *
     * @param table         The name of the table to switch to (e.g., Phonetic, CJ).
     * @param numberMapping Whether the table supports number mapping.
     * @param symbolMapping Whether the table supports symbol mapping.
     */
    public void setTableName(String table, boolean numberMapping, boolean symbolMapping) {
        if (DEBUG)
            Log.i(TAG, "SearchService.setTablename()");
        // Validate table name before setting
        if (!isValidTableName(table)) {
            Log.e(TAG, "setTableName(): Invalid table name: " + table);
            throw new IllegalArgumentException("Invalid table name: " + table);
        }
        boolean changed = !table.equals(tablename);
        if (changed) endPhrasesOfTable(tablename);
        dbadapter.setTableName(table);
        tablename = table;
        hasNumberMapping = numberMapping;
        hasSymbolMapping = symbolMapping;

        //Jeremy '15,6,21 set max code length
        maxCodeLength = tablename.startsWith(LIME.DB_TABLE_CJ) ? 5 : 4;
    }

    public void setSymbolMapping(boolean symbolMapping) {
        hasSymbolMapping = symbolMapping;
    }

    private static Thread emojiPreloadThread;

    /**
     * Gets related phrase suggestions for a parent word.
     *
     * <p>This method delegates to LimeDB.getRelatedPhrase() to retrieve related phrase
     * candidates that can follow the given parent word. Results are cached per stage
     * ("I|word" initial page / "F|word" full page — the '15,6,8 TODO) and invalidated
     * when related learning updates the word's records.
     *
     * @param word The parent word to get related phrases for
     * @param getAllRecords If true, returns up to FINAL_RESULT_LIMIT; if false, returns up to INITIAL_RESULT_LIMIT
     * @return List of Mapping objects containing related phrase suggestions
     * @throws RemoteException if database error occurs
     */
    public List<Mapping> getRelatedByWord(String word, boolean getAllRecords) throws RemoteException {
        if (relatedcache == null)
            relatedcache = new ConcurrentHashMap<>(LIME.SEARCHSRV_RESET_CACHE_SIZE);
        String cachedKey = (getAllRecords ? "F|" : "I|") + word;
        List<Mapping> cached = relatedcache.get(cachedKey);
        if (cached != null) return cached;

        List<Mapping> result = dbadapter.getRelatedPhrase(word, getAllRecords);
        if (result != null) {
            if (relatedcache.size() >= LIME.SEARCHSRV_RESET_CACHE_SIZE) relatedcache.clear();
            relatedcache.put(cachedKey, result);
        }
        return result;
    }

    /**
     * The same with the text before the cursor. In a build with the language model, the words come from it.
     *
     * @param before the original text before the cursor. It ends with {@code word}.
     */
    public List<Mapping> getRelatedByWord(String word, String before, boolean getAllRecords) throws RemoteException {
        // No cache: the text before the word is always another one, and one call is short.
        List<Mapping> next = dbadapter.nextWords(before, word, getAllRecords);
        return next == null ? getRelatedByWord(word, getAllRecords) : next;
    }

    //Add by jeremy '10, 4,1
    /**
     * Retrieves the list of input codes for a given word and displays it.
     * <p>
     * Used for reverse lookup features.
     *
     * @param word The word to look up.
     */
    public void getCodeListStringFromWord(final String word) {

        String result = dbadapter.getCodeListStringByWord(word);
        if (isReverseLookupResult(result)) {
            // Android can keep a history of the notifications.
            if (!privateField) LIMEUtilities.showNotification(
                    mContext, true, mContext.getText(R.string.ime_setting), result, new Intent(mContext, LIMESettings.class));

            if (mContext instanceof LIMEService) {
                ((LIMEService) mContext).showReverseLookup(result);
            } else {
                Toast.makeText(mContext, result, Toast.LENGTH_SHORT).show();
            }
        }

    }

    private static boolean isReverseLookupResult(String result) {
        return result != null && !result.trim().isEmpty() && result.contains("=");
    }

    /**
     * The key of the cache of key names for these typed keys, with the table and the layout of 注音.
     *
     * @param code The input code.
     * @return A unique string key for the cache.
     */
    private String cacheKey(String code) {
        String layout = mLIMEPref != null && LIME.DB_TABLE_PHONETIC.equals(tablename) ? mLIMEPref.getPhoneticKeyboardType() : "";
        return tablename + "|" + layout + "|" + code;
    }

    /*
    * Jeremy '15,7,12 synchronized the method called from LIMEService only
    */
    /**
     * Retrieves a list of candidate mappings for a given input code.
     * <p>
     * The list has the typed keys and then the results of lime-core. It has only the typed keys if the database is not ready.
     *
     * @param code          The input code to search for.
     * @param softkeyboard  True if input is from software keyboard, false for hardware.
     * @param getAllRecords has no effect on the list, which is always complete
     * @return A list of matching {@link Mapping} objects.
     * @throws RemoteException If a database error occurs.
     */
    public List<Mapping> getMappingByCode(String code, boolean softkeyboard, boolean getAllRecords) throws RemoteException {
        int turn = newLdSearch(code);
        List<Mapping> result;
        if (Looper.myLooper() == Looper.getMainLooper()) {
            // lime-core never searches in the main thread. The end key waits for the list, but only half a second.
            FutureTask<List<Mapping>> search = new FutureTask<>(() -> getMappingByCode(code, softkeyboard, getAllRecords, turn));
            new Thread(search, "LIME search").start();
            try {
                result = search.get(500, TimeUnit.MILLISECONDS);
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
                result = null;
            } catch (ExecutionException | TimeoutException e) {
                Log.w(TAG, "getMappingByCode(): no list for the main thread", e);
                result = null;
            }
        } else {
            result = getMappingByCode(code, softkeyboard, getAllRecords, turn);
        }
        return result == null ? new LinkedList<>() : result;
    }

    /**
     * For a search in another thread.
     *
     * @param turn from {@link #newLdSearch}
     * @return null if a newer key is there, or if the input ended. Then show nothing.
     */
    @Nullable
    public synchronized List<Mapping> getMappingByCode(String code, boolean softkeyboard, boolean getAllRecords, int turn) throws RemoteException {
        if (DEBUG) Log.i(TAG, "getMappingByCode(): code=" + code);

        // Handle null or empty code gracefully
        if (code == null || code.isEmpty()) {
            if (DEBUG)
                Log.w(TAG, "getMappingByCode(): code is null or empty, returning empty list");
            return new LinkedList<>();
        }

        // Handle null dbadapter gracefully (e.g., when SearchServer created with null context)
        if (mLIMEPref==null || dbadapter == null) {
            if (DEBUG)
                Log.w(TAG, "getMappingByCode(): mLIMEPref or dbadapter is null, returning empty list");
            return new LinkedList<>();
        }

        // Check if system need to reset cache

        //check reset cache with local variable instead of reading from shared preference for better performance
        if (mResetCache) {
            initialCache();
            mResetCache = false;
        }

        // Jeremy '11,9, 3 remove cached keyname when request full records
        if (getAllRecords) keynamecache.remove(cacheKey(code));

        isPhysicalKeyboardPressed = !softkeyboard;
        List<Mapping> found = dbadapter.searchLd(code, softkeyboard, mLIMEPref.getSmartChineseInput(), getAllRecords, turn);
        // A newer key is there, so nobody needs this list.
        if (found != null && found.isEmpty()) return null;
        List<Mapping> result = new LinkedList<>();
        Mapping self = new Mapping();
        self.setWord(code);
        self.setCode(code);
        self.setComposingCodeRecord();
        result.add(self);
        if (found != null) result.addAll(found);
        guessEnglish(result);
        return result;
    }

    /**
     * For each new key, in the thread that gets the keys. It stops the searches for older keys, and never waits.
     *
     * @param keys all keys that the user typed and did not pick yet
     */
    public int newLdSearch(String keys) {
        LimeDB db = dbadapter;
        return db == null || keys == null ? 0 : db.newLdSearch(keys);
    }

    /**
     * Puts a candidate into the application and tells it to the learning of lime-core. It waits only for {@code commitText}.
     *
     * @param hasKeys the user typed keys for it. A related word has none.
     * @param isFirst the first result of the list. As in lime-core, it teaches no word, because the user only confirmed the order.
     */
    public void commit(Mapping picked, boolean hasKeys, boolean isFirst, Runnable commitText) {
        LimeDB db = dbadapter;
        // The session must not even know a pick of a private field. Its phrases would wait for the end of a later input.
        if (db == null || privateField || !hasKeys || picked.isRelatedPhraseRecord() || picked.isEmojiRecord() || picked.isChinesePunctuationSymbolRecord()
                || picked.isEnglishSuggestionRecord() || picked.isCompletionSuggestionRecord()
                || picked.isComposingCodeRecord()) { // The typed keys themselves are no pick.
            commitText.run();
            if (db != null && !privateField && picked.isEnding() && !isFirst) {
                db.learnLdPhrases(Collections.singletonList(picked.getPword() + picked.getWord()), true);
            }
        } else db.commitLd(picked, isFirst, commitText);
    }

    /**
     * Converts a code to its corresponding Emoji mappings.
     * <p>
     * Results are cached in {@code emojicache} to optimize repeated lookups.
     *
     * @param code The code to convert.
     * @param type The type of conversion (internal DB parameter).
     * @return A list of Emoji mappings.
     */
    public List<Mapping> emojiConvert(String code, int type){
        if(code != null){
            if(emojicache == null){
                emojicache = new ConcurrentHashMap<>(LIME.SEARCHSRV_RESET_CACHE_SIZE);
            }
            String cacheKey = type + ":" + code;
            List<Mapping> results = emojicache.get(cacheKey);
            if (results == null) {
                results = dbadapter.emojiConvert(code, type);
                emojicache.put(cacheKey, results);
            }
            return results;
        }
        return null;
    }

    public List<Mapping> findEmojiForCandidate(String code, LimeDB.EmojiLocale locale, int limit) {
        if (code != null) {
            if (emojicache == null) {
                emojicache = new ConcurrentHashMap<>(LIME.SEARCHSRV_RESET_CACHE_SIZE);
            }
            String cacheKey = "v2:" + locale.name() + ":" + code + ":" + limit;
            List<Mapping> results = emojicache.get(cacheKey);
            if (results == null) {
                results = dbadapter.findEmojiForCandidate(code, locale, limit);
                emojicache.put(cacheKey, results);
            }
            return results;
        }
        return null;
    }

    public List<Mapping> searchEmoji(String query, LimeDB.EmojiLocale locale, int limit) {
        if (query != null) {
            if (emojicache == null) {
                emojicache = new ConcurrentHashMap<>(LIME.SEARCHSRV_RESET_CACHE_SIZE);
            }
            String cacheKey = "search:" + locale.name() + ":" + query + ":" + limit;
            List<Mapping> results = emojicache.get(cacheKey);
            if (results == null) {
                results = dbadapter.searchEmoji(query, locale, limit);
                emojicache.put(cacheKey, results);
            }
            return results;
        }
        return null;
    }

    public List<Mapping> loadRecentEmoji(int limit) {
        if (emojicache == null) {
            emojicache = new ConcurrentHashMap<>(LIME.SEARCHSRV_RESET_CACHE_SIZE);
        }
        String cacheKey = "recent:" + limit;
        List<Mapping> results = emojicache.get(cacheKey);
        if (results == null) {
            results = dbadapter.loadRecentEmoji(limit);
            emojicache.put(cacheKey, results);
        }
        return results;
    }

    public synchronized List<List<String>> loadEmojiCategoryPages() {
        // A reset on another thread can take the pages away, so read them once.
        List<List<String>> cached = emojiCategoryPagesCache;
        if (cached != null) {
            return copyEmojiCategoryPages(cached);
        }

        List<List<String>> pages = new ArrayList<>();
        LimeDB db = dbadapter;
        if (db == null) {
            return pages;
        }
        List<Mapping> recent = loadRecentEmoji(32);
        pages.add(mappingWords(recent));
        pages.addAll(db.loadEmojiCategoryPages());
        emojiCategoryPagesCache = copyEmojiCategoryPages(pages);
        return pages;
    }

    public boolean hasEmojiCategoryPagesCache() {
        return emojiCategoryPagesCache != null;
    }

    public boolean isEmojiCategoryPreloadRunning() {
        return emojiPreloadThread != null && emojiPreloadThread.isAlive();
    }

    public void preloadEmojiCategoryPages() {
        if (isEmojiCategoryPreloadRunning()) return;
        emojiPreloadThread = new Thread(() -> {
            try {
                loadEmojiCategoryPages();
            } catch (Exception e) {
                Log.e(TAG, "Error preloading emoji category pages", e);
            }
        }, "emoji-category-preload");
        emojiPreloadThread.start();
    }

    private static List<String> mappingWords(List<Mapping> mappings) {
        List<String> words = new ArrayList<>();
        if (mappings == null) {
            return words;
        }
        for (Mapping mapping : mappings) {
            if (mapping != null && mapping.getWord() != null && !mapping.getWord().isEmpty()
                    && !words.contains(mapping.getWord())) {
                words.add(mapping.getWord());
            }
        }
        return words;
    }

    private static List<List<String>> copyEmojiCategoryPages(List<List<String>> source) {
        List<List<String>> copy = new ArrayList<>();
        if (source == null) {
            return copy;
        }
        for (List<String> page : source) {
            copy.add(page == null ? new ArrayList<>() : new ArrayList<>(page));
        }
        return copy;
    }

    /**
     * In a private field, for example for a password or in a window without a history, nothing of the input is stored, and nothing waits
     * to be stored later. Call it at the start of each field. What the user typed in the field before it can still be stored.
     */
    public void setPrivateField(boolean isPrivate) {
        if (privateField == isPrivate) return;
        privateField = isPrivate;
        synchronized (LD_LOCK) {
            LDPhraseList = null; // An open phrase does not go on in another field.
        }
    }

    public void recordEmojiUsage(String value) {
        if (privateField) return;
        // On the main thread the write comes later. Before it, a search would only fill the caches with the old order again.
        dbadapter.recordEmojiUsage(value, System.currentTimeMillis() / 1000L, SearchServer::forgetEmoji);
    }

    private static void forgetEmoji() {
        ConcurrentHashMap<String, List<Mapping>> cache = emojicache;
        if (cache != null) cache.clear();
        emojiCategoryPagesCache = null;
    }

    /**
     * Learn a picked English suggestion by incrementing its score in the scored dictionary.
     * Delegates to LimeDB (UPDATE-only, +1). See docs/ENG_AUTO_COMPLETION.md "Learning".
     */
    public void recordEnglishUsage(String word) {
        if (dbadapter != null && !privateField) {
            dbadapter.recordEnglishUsage(word);
        }
    }

    /**
     * The guess of issue 235 for a list of lime-core: an English word stays as typed, unless a phrase that lime-core knows takes
     * every key. All other keys write the first result. In a table without tones, they stay as typed if the first result leaves
     * keys that begin no code, or if it is a joined phrase whose words do not fit together, for example for a number.
     */
    private void guessEnglish(List<Mapping> list) throws RemoteException {
        Mapping self = list.get(0), first = list.size() > 1 ? list.get(1) : null;
        String letters = self.getCode().trim(); // The first space can be a tone of 注音.
        if (first != null && first.isChinesePunctuationSymbolRecord()) return;
        if (first != null && first.isExactMatchToCodeRecord() && (first.getFound().sources & LimeLd.BUILT) == 0) return;
        boolean phonetic = tablename.equals(LIME.DB_TABLE_PHONETIC);
        int taken = first == null ? 0 : first.getFound().keys;
        boolean noCode = first != null && !phonetic && taken < letters.length() && !dbadapter.beginsCode(withoutEndMark(letters.substring(taken)));
        boolean loose = first != null && (first.getFound().sources & LimeLd.BUILT) != 0 && (first.getFound().flags & LimeLd.LOOSE) != 0;
        List<Mapping> longer = letters.length() > maxCodeLength ? getEnglishSuggestions(letters) : Collections.emptyList();
        self.setDefaultChoice(noCode || loose || !longer.isEmpty()
                || letters.length() > maxCodeLength && isEnglishWord(phonetic ? letters : withoutEndMark(letters)));
        if (longer.isEmpty()) return;
        Mapping suggestion = longer.get(0);
        suggestion.setRuntimeBuiltPhraseRecord();
        suggestion.setCode(self.getCode());
        list.add(1, suggestion);
    }

    /** Asks for the word itself. The English suggestions are only longer words. */
    private boolean isEnglishWord(String keys) {
        for (int i = 0; i < keys.length(); i++) {
            char key = keys.charAt(i);
            if (!(key >= 'a' && key <= 'z' || key >= 'A' && key <= 'Z')) return false;
        }
        return dbadapter.isEnglishWord(keys.toLowerCase(Locale.US));
    }

    /** A comma or a full stop after the keys belongs to the sentence. A longer code with it begins with the other keys. */
    private static String withoutEndMark(String keys) {
        return keys.length() > 1 && (keys.endsWith(",") || keys.endsWith(".")) ? keys.substring(0, keys.length() - 1) : keys;
    }

    /**
     * Determines the actual length of the code matched by a selected mapping.
     * <p>
     * Useful for separating the matched portion of the input from the remaining buffer.
     *
     * @param selectedMapping The user-selected mapping.
     * @param currentCode     The current input buffer.
     * @return The length of the code corresponding to the selection.
     */
    protected int getRealCodeLength(final Mapping selectedMapping, String currentCode) {
        if (DEBUG)
            Log.i(TAG, "getRealCodeLength()");

        // lime-core knows the keys of its result. Every other candidate, for example an English word, takes all keys.
        LimeLd.Found found = selectedMapping.getFound();
        return found == null ? currentCode.length() : Math.min(found.keys, currentCode.length());
    }


     /**
     * Initializes or resets all internal caches (mappings, English words, emojis, etc.).
     * <p>
     * Clears existing caches and allocates new concurrent hashmaps.
     */
    public void initialCache() {
        try {
            clear();
        } catch (RemoteException e) {
            Log.e(TAG, "Error in search operation", e);
        }
        engcache = new ConcurrentHashMap<>(LIME.SEARCHSRV_RESET_CACHE_SIZE);
        emojicache = new ConcurrentHashMap<>(LIME.SEARCHSRV_RESET_CACHE_SIZE);
        relatedcache = new ConcurrentHashMap<>(LIME.SEARCHSRV_RESET_CACHE_SIZE);
        emojiCategoryPagesCache = null;
        keynamecache = new ConcurrentHashMap<>(LIME.SEARCHSRV_RESET_CACHE_SIZE);
    }


    private void learnPick(Mapping picked, String table) {
        // Learning scores a runtime phrase itself. Its candidate has no row, so its score means nothing here.
        if (!picked.isRuntimeBuiltPhraseRecord()) dbadapter.addScore(picked, table);
    }

    private static final Object LD_LOCK = new Object();

    /**
     * Tasks to perform after an input session finishes.
     * <p>
     * Spawns a background thread to:
     * <ul>
     *     <li>Learn related phrases from the recent score list.</li>
     *     <li>Update user dictionary/scores.</li>
     *     <li>Process LD phrases if applicable.</li>
     * </ul>
     *
     * @throws RemoteException If a database error occurs.
     */
    public void postFinishInput() throws RemoteException {

        List<Mapping> scores;
        synchronized (scorelist) {
            scores = new ArrayList<>(scorelist);
            scorelist.clear();
        }
        ArrayList<List<Mapping>> phrases = takeFinishedPhrases();
        // The user can switch the table before the worker runs.
        final String table = tablename;
        endLdInput(); // Before the thread, which asks for the inputs that ended.
        new Thread(() -> {
            // The pairs and the phrases of continuous typing are two ways to the same input, so each has the whole list.
            List<String> counted = countedLdInputs(true);
            learnRelatedPhrase(scores, new ArrayList<>(counted));
            learnLDPhrase(phrases, table, counted);
        }).start();
    }

    /** × in the keyboard. False: nothing changed. Not in the main thread. */
    public boolean removeLearned(Mapping candidate) {
        LimeDB db = dbadapter;
        return db != null && !privateField && db.removeLearned(candidate);
    }

    /** See {@link LimeDB#canRemove}. Not in the main thread. */
    public boolean canRemove(Mapping candidate) {
        LimeDB db = dbadapter;
        return db != null && !privateField && db.canRemove(candidate);
    }

    /** See {@link LimeDB#isModelPhrase}. Not in the main thread. */
    public boolean isModelPhrase(String word) {
        LimeDB db = dbadapter;
        return db != null && db.isModelPhrase(word);
    }

    /** See {@link LimeDB#codes}. */
    public List<String> codes(String word) {
        LimeDB db = dbadapter;
        return db == null ? Collections.emptyList() : db.codes(word);
    }

    /** See {@link LimeDB#codeKeys}. */
    public List<String[]> codeKeys() {
        LimeDB db = dbadapter;
        return db == null ? Collections.emptyList() : db.codeKeys();
    }

    /** 編輯字碼, see {@link LimeDB#changeCode}. Not in the main thread. */
    public boolean changeCode(String word, String old, String code) {
        LimeDB db = dbadapter;
        if (db == null || privateField || !db.changeCode(word, old, code)) return false;
        initialCache();
        return true;
    }

    /** 記住新詞. False: nothing changed. Not in the main thread. */
    public boolean remember(List<LimePhrases.Unit> units) {
        LimeDB db = dbadapter;
        return db != null && !privateField && db.remember(units);
    }

    /** See {@link LimeDB#completeUnits}. */
    public List<LimePhrases.Unit> completeUnits(List<LimePhrases.Unit> units) {
        LimeDB db = dbadapter;
        return db == null ? units : db.completeUnits(units);
    }

    /** See {@link LimeDB#charactersLike}. */
    public List<LimePhrases.Unit> charactersLike(LimePhrases.Unit unit) {
        LimeDB db = dbadapter;
        return db == null ? Collections.singletonList(unit) : db.charactersLike(unit);
    }

    /** Call it after each commit and each cancel. It never waits. */
    public void endLdInput() {
        LimeDB db = dbadapter;
        if (db != null) db.endLdInput();
    }

    private static ArrayList<List<Mapping>> takeFinishedPhrases() {
        ArrayList<List<Mapping>> phrases = new ArrayList<>();
        synchronized (LD_LOCK) {
            if (LDPhraseListArray != null) {
                phrases.addAll(LDPhraseListArray);
                LDPhraseListArray.clear();
            }
        }
        return phrases;
    }

    /** A phrase belongs to the table it was typed in. Its codes mean nothing in the next one. */
    private void endPhrasesOfTable(String table) {
        synchronized (LD_LOCK) {
            LDPhraseList = null;
        }
        ArrayList<List<Mapping>> phrases = takeFinishedPhrases();
        if (!phrases.isEmpty()) new Thread(() -> learnLDPhrase(phrases, table, countedLdInputs(false))).start();
    }

    private List<String> countedLdInputs(boolean taking) {
        LimeDB db = dbadapter;
        return db == null ? new ArrayList<>() : db.countedLdInputs(taking);
    }

    /**
     * Learns associations between consecutive words in a sentence (related phrases).
     *
     * @param localScorelist The list of mappings selected during the session.
     */
    private void learnRelatedPhrase(List<Mapping> localScorelist) {
        learnRelatedPhrase(localScorelist, new ArrayList<>());
    }

    private void learnRelatedPhrase(List<Mapping> localScorelist, List<String> counted) {
        List<String> phrases = new ArrayList<>();
        if (localScorelist != null) {
            if (DEBUG)
                Log.i(TAG, "learnRelatedPhrase(), localScorelist.size=" + localScorelist.size());
            if (mLIMEPref.getLearnRelatedWord() && localScorelist.size() > 1) {
                for (int i = 0; i < localScorelist.size(); i++) {
                    Mapping unit = localScorelist.get(i);
                    if (unit == null) {
                        continue;
                    }
                    if (i + 1 < localScorelist.size()) {
                        Mapping unit2 = localScorelist.get((i + 1));
                        if (unit2 == null) {
                            continue;
                        }
                        if (unit.getWord() != null && !unit.getWord().isEmpty()

                                && unit2.getWord() != null && !unit2.getWord().isEmpty()

                                &&
                                (unit.isExactMatchToCodeRecord() || unit.isPartialMatchToCodeRecord()
                                || unit.isRelatedPhraseRecord()) // use record type to identify records. Jeremy '15,6,4

                                &&
                                PhraseLearning.validSecond(unit2) && !unit2.isEnding() // It counted as the complete word already.

                                //allow unit2 to be chinese punctuation symbols.
                                //&& !unit.getCode().equals(unit.getWord())//Jeremy '12,6,13 avoid learning mixed mode english
                                //&& !unit2.getCode().equals(unit2.getWord())
                                ///&& unit2.getId() !=null
                                ) {

                            int score;

                            //if (unit.getId() != null && unit2.getId() != null) //Jeremy '12,7,2 eliminate learning english words.
                            score = dbadapter.addOrUpdateRelatedPhraseRecord(unit.getWord(), unit2.getWord());
                            // Invalidate related cache (both stage keys) — mirrors iOS.
                            if (relatedcache != null) {
                                relatedcache.remove("I|" + unit.getWord());
                                relatedcache.remove("F|" + unit.getWord());
                            }
                            if (DEBUG)
                                Log.i(TAG, "learnRelatedPhrase(), the return score = " + score);
                            //Jeremy '12,6,7 learn LD phrase if the score of userdic is > 20
                            // One input with these two picks is in the learning of lime-core already.
                            if (counted.remove(unit.getWord() + unit2.getWord())) continue;
                            // lime-core needs no code for a phrase, and it knows some phrases also if LIME learns no new ones.
                            if (score > 20) phrases.add(unit.getWord() + unit2.getWord());
                        }
                    }
                }
            }
        }
        if (dbadapter != null) dbadapter.learnLdPhrases(phrases, false);
    }

    private void learnLDPhrase(ArrayList<List<Mapping>> phrases) {
        learnLDPhrase(phrases, tablename);
    }

    private void learnLDPhrase(ArrayList<List<Mapping>> phrases, String table) {
        learnLDPhrase(phrases, table, new ArrayList<>());
    }

    /** Each of {@code counted}, the inputs that lime-core has counted, takes the place of one phrase here. */
    private void learnLDPhrase(ArrayList<List<Mapping>> phrases, String table, List<String> counted) {
        if (phrases == null) return;
        for (List<Mapping> phrase : phrases) {
            Set<String> saved = new HashSet<>();
            StringBuilder whole = new StringBuilder();
            for (Mapping part : phrase) if (part != null) whole.append(part.getWord());
            if (counted.remove(whole.toString())) continue;
            PhraseLearning.learn(phrase, LIME.DB_TABLE_PHONETIC.equals(table),
                    word -> dbadapter.getMappingByWord(word, table),
                    (code, word) -> {
                        if (saved.add(word)) dbadapter.learnLdPhrases(Collections.singletonList(word), false);
                    });
        }
    }

    /**
     * Converts an internal key code/string to its display name.
     *
     * @param code The key code.
     * @return The display name for the key.
     */
    public String keyToKeyname(String code) {
        return keyToKeyname(code, null, null);
    }

    /**
     * Converts a code using IM metadata already loaded by the IME lifecycle.
     * Null metadata preserves the legacy database lookup behavior.
     */
    public String keyToKeyname(String code, String imKeys, String imKeynames) {
        //Jeremy '11,6,21 Build cache according using cachekey

        String cacheKey = cacheKey(code);
        String result = keynamecache.get(cacheKey);
        if (result == null) {
            //loadDBAdapter(); openLimeDatabase();
            result = dbadapter.keyToKeyName(code, tablename, true, imKeys, imKeynames);
            // With two meanings of a key, the reading is there only after the search.
            if (!LimeDB.hasTwoMeanings(tablename, mLIMEPref)) keynamecache.put(cacheKey, result);
        }
        return result;
    }

    /**
     * Renamed from addUserDict and pass parameter with mapping directly Jeremy '12,6,5
     * Renamed to learnRelatedPhraseAndUpdateScore Jeremy '15,6,4
     */

    /**
     * Updates the score of a mapping and learns it as a related phrase.
     * <p>
     * This spawns a background thread to update the score cache and persistent storage asynchronously.
     *
     * @param updateMapping The mapping to update/learn.
     */
    public void learnRelatedPhraseAndUpdateScore(Mapping updateMapping)
    //String id, String code, String word,
    //String pword, int score, boolean isDictionary)
    {
        if (DEBUG) Log.i(TAG, "learnRelatedPhraseAndUpdateScore() ");

        // Temp final Mapping Object For updateMapping thread.
        if (updateMapping != null && !privateField) {
            final Mapping updateMappingTemp = new Mapping(updateMapping);
            synchronized (scorelist) {
                scorelist.add(updateMappingTemp);
            }
            final String table = tablename;
            Thread UpdatingThread = new Thread() {
                public void run() {
                    learnPick(updateMappingTemp, table);
                }
            };
            UpdatingThread.start();
        }
    }

    /** A picked emoji or sign. It can be the second text of a pair, and it has no row in the table. */
    public void learnMark(Mapping picked) {
        if (picked == null || privateField) return;
        synchronized (scorelist) {
            scorelist.add(new Mapping(picked));
        }
    }

    /** The newest pick that waits for its pair, for {@link #endChainBefore}. */
    public Mapping lastPick() {
        synchronized (scorelist) {
            return scorelist.isEmpty() ? null : scorelist.get(scorelist.size() - 1);
        }
    }

    /** Another text came into the field before this pick, so it makes no pair with the pick before it. */
    public void endChainBefore(Mapping pick) {
        synchronized (scorelist) {
            for (int i = scorelist.size() - 1; i > 0; i--) {
                if (scorelist.get(i) != pick) continue;
                scorelist.add(i, null); // learnRelatedPhrase makes no pair with it.
                return;
            }
        }
    }

    /**
     * Adds a mapping to the Learning Dictionary (LD) phrase buffer.
     *
     * @param mapping The mapping to add.
     * @param ending  True if this mapping ends the current phrase sequence.
     */
    public void addLDPhrase(Mapping mapping,//String id, String code, String word, int score,
                            boolean ending) {
        if (privateField || mLIMEPref != null && !mLIMEPref.getLearnPhrase()) {
            return;
        }

        synchronized (LD_LOCK) {
            if (LDPhraseListArray == null) LDPhraseListArray = new ArrayList<>();
            if (LDPhraseList == null) LDPhraseList = new LinkedList<>();
            if (mapping != null) LDPhraseList.add(mapping);
            if (ending) {
                if (LDPhraseList.size() > 1) LDPhraseListArray.add(LDPhraseList);
                LDPhraseList = new LinkedList<>();
            }
        }
    }

    /**
     * Retrieves the list of installed keyboards.
     *
     * @return A list of {@link Keyboard} objects.
     * @throws RemoteException If a database error occurs.
     */
    public List<Keyboard> getKeyboardConfigList() throws RemoteException {
        //if(dbadapter == null){dbadapter = new LimeDB(ctx);}
        return dbadapter.getKeyboardConfigList();
    }

    /**
     * Retrieves the list of Input Methods (IMs).
     *
     * @return A list of {@link ImConfig} objects with soft keyboard settings of all activated IM.
     * @throws RemoteException If a database error occurs.
     */
    public List<ImConfig> getAllImKeyboardConfigList() throws RemoteException {
        return dbadapter.getImConfigList(null, LIME.DB_IM_COLUMN_KEYBOARD);
    }


    /**
     * Clears all runtime caches (mappings, english, emoji, key names).
     * <p>
     * The picks of the present input are no cache: they exist only in {@link #scorelist} until {@link #postFinishInput}
     * learns them. LIME and its settings make a SearchServer of their own in the process of the keyboard, also while the
     * user is still in a field.
     *
     * @throws RemoteException If a database error occurs.
     */
    public void clear() throws RemoteException {
        if (engcache != null) {
            engcache.clear();
        }
        if (emojicache != null) {
            emojicache.clear();
        }
        if (keynamecache != null) {
            keynamecache.clear();
        }
    }

    private static String lastEnglishWord = null;
    private static boolean noSuggestionsForLastEnglishWord = false;

    /**
     * Retrieves English word suggestions for a given prefix.
     *
     * @param word The prefix or word to search for.
     * @return A list of English word mappings.
     * @throws RemoteException If a database error occurs.
     */
    public synchronized List<Mapping> getEnglishSuggestions(String word) throws RemoteException {

        long startTime=0;
        if(DEBUG){
            startTime = System.currentTimeMillis();
            Log.i(TAG,"getEnglishSuggestions()");
        }

        List<Mapping> result = new LinkedList<>();

        //Jeremy '15,7,16 return zero result if last query returns no result
        if(!( word.length()>1 &&lastEnglishWord!=null &&word.startsWith(lastEnglishWord) && noSuggestionsForLastEnglishWord  ) ) {

            List<Mapping> cacheTemp = engcache.get(word);

            if (cacheTemp != null) {
                result.addAll(cacheTemp);
            } else {
                List<String> tempResult = dbadapter.getEnglishSuggestions(word);
                if (tempResult == null) return result; // The database is not available now.
                for (String u : tempResult) {
                    Mapping temp = new Mapping();
                    temp.setWord(u);
                    temp.setEnglishSuggestionRecord();
                    result.add(temp);
                }
                if (!result.isEmpty()) {
                    engcache.put(word, result);
                }
            }

            noSuggestionsForLastEnglishWord = result.isEmpty();
            lastEnglishWord = word;
        }

        if(DEBUG){
            Log.i(TAG,"getEnglishSuggestions() time elapsed =" + (System.currentTimeMillis() - startTime));
        }

        return result;

    }


    /**
     * Retrieves the selection key string for the current keyboard.
     * <p>
     * Selection keys are used for selecting candidates (e.g., "1234567890" or "asdfghjkl;").
     *
     * @return The selection key characters string.
     * @throws RemoteException If a database error occurs.
     */
    public String getSelkey() throws RemoteException {
        if (DEBUG)
            Log.i(TAG, "getSelkey():hasNumber:" + hasNumberMapping + "hasSymbol:" + hasSymbolMapping);
        String selkey;
        String table = tablename;
        if (tablename.equals(LIME.DB_TABLE_PHONETIC)) {
            table = tablename + mLIMEPref.getPhoneticKeyboardType();
        }
        if (selKeyMap.get(table) == null || selKeyMap.isEmpty()) {
            //if(dbadapter == null){dbadapter = new LimeDB(ctx);}
            selkey = dbadapter.getImConfig(tablename, "selkey");
            if (DEBUG)
                Log.i(TAG, "getSelkey():selkey from db:" + selkey);
            boolean isPhonetic = tablename.equals(LIME.DB_TABLE_PHONETIC);
            boolean isDayi = tablename.equals(LIME.DB_TABLE_DAYI);
            boolean isStandardPhonetic = isPhonetic
                    && mLIMEPref.getPhoneticKeyboardType().equals(LIME.DB_TABLE_PHONETIC);
            // Behaviour-preserving extraction. The per-IM mapping flags ARE the selkey policy (e.g.
            // array has hasNumberMapping=true even though ARRAY_KEY carries no digit root; the
            // phonetic flags already encode the ETEN26/HSU keyboard type) — so this policy is NOT
            // derivable from imkeys. Pass the flags as PARAMS to the pure resolveSelkey: this retires
            // the decision-reads (a param-pass, not a boolean-operator read on the field) with ZERO behaviour
            // change. resolveSelkey is characterized per built-in IM in GetSelkeyTest.
            selkey = resolveSelkey(selkey, hasNumberMapping, hasSymbolMapping, isPhonetic, isDayi, isStandardPhonetic);
            if (DEBUG)
                Log.i(TAG, "getSelkey():selkey:" + selkey);
            selKeyMap.put(table, selkey);
        }
        return selKeyMap.get(table);
    }

    // Pure, BEHAVIOUR-PRESERVING extraction of getSelkey's original inline decision (W-F). A
    // configured 10-char selkey is used as-is unless it collides with a root (a letter, or a digit
    // when digits are roots); otherwise the HARDCODED fallback selkey set is chosen (the same
    // "'[]-\^&*()" / "!@#$%^&*()" / "1234567890" sets as before). hasNumberRoot / hasSymbolRoot are
    // the per-IM mapping flags, passed straight through from getSelkey — NOT derived from imkeys
    // (array/phonetic prove the selkey policy is not derivable). Fully branch-covered in GetSelkeyTest.
    static String resolveSelkey(String configuredSelkey, boolean hasNumberRoot, boolean hasSymbolRoot,
                                boolean isPhonetic, boolean isDayi, boolean isStandardPhonetic) {
        boolean valid = configuredSelkey != null && configuredSelkey.length() == 10;
        if (valid) {
            for (int i = 0; i < 10; i++) {
                char c = configuredSelkey.charAt(i);
                if (Character.isLetter(c) || (hasNumberRoot && Character.isDigit(c))) {
                    valid = false;
                    break;
                }
            }
        }
        if (!valid || isPhonetic) {
            if (hasNumberRoot && hasSymbolRoot) {
                return (isDayi || isStandardPhonetic) ? "'[]-\\^&*()" : "!@#$%^&*()";
            } else if (hasNumberRoot) {
                return "'[]-\\^&*()";
            } else {
                return "1234567890";
            }
        }
        return configuredSelkey;
    }

    // ============================================================================
    // UI-Compatible Methods - Delegates to LimeDB for database operations
    // These methods allow UI components to access database operations through
    // SearchServer instead of directly accessing LimeDB, maintaining architectural
    // separation and enabling centralized caching/logging if needed in the future.
    // ============================================================================

    /**
     * Gets IM records filtered by code and/or configEntry.
     * 
     * <p>This method delegates to LimeDB.getIm() to retrieve IM information records.
     * UI components should use this method instead of directly accessing LimeDB.
     * 
     * @param code The IM code to filter by, or null/empty for all
     * @param configEntry The IM configEntry to filter by, or null/empty for all
     * @return List of Im objects, or empty list if database error
     */
    public List<ImConfig> getImConfigList(String code, String configEntry) {
        if (dbadapter == null) {
            Log.e(TAG, "getIm(): dbadapter is null");
            return new ArrayList<>();
        }
        return dbadapter.getImConfigList(code, configEntry);
    }

    /**
     * Gets a list of all keyboards from the database.
     * 
     * <p>This method delegates to LimeDB.getKeyboard() to retrieve keyboard records.
     * UI components should use this method instead of directly accessing LimeDB.
     * 
     * @return List of Keyboard objects, or empty list if database error
     */
    public List<Keyboard> getKeyboard() {
        if (dbadapter == null) {
            Log.e(TAG, "getKeyboard(): dbadapter is null");
            return new ArrayList<>();
        }
        return dbadapter.getKeyboardConfigList();
    }


    /**
     * Counts the number of mapping records in a table.
     * 
     * <p>This method delegates to LimeDB.countRecords() to count mapping records.
     * UI components should use this method instead of directly accessing LimeDB.
     * 
     * @param imCode The table name to count records in
     * @return The number of records, or 0 if database error
     */


    public String getImConfig(String imCode, String field) {
        if (dbadapter == null || imCode == null) {
            Log.e(TAG, "getImConfig(): dbadapter or imCode is null");
            return "";
        }
        return dbadapter.getImConfig(imCode, field);
    }

    // Active phonetic root set resolved by keyboard type (BPMF / ETEN26 / HSU / ETEN). The stored
    // "imkeys" meta is always BPMF, so acceptance must call this — not getImConfig — for the
    // phonetic IM, else eten26/hsu wrongly compose BPMF's digits / ; / - . Mirrors iOS imKeysForTable.
    public String getPhoneticImKeys(String phoneticKeyboardType) {
        if (dbadapter == null) {
            Log.e(TAG, "getPhoneticImKeys(): dbadapter is null");
            return "";
        }
        return dbadapter.getPhoneticImKeys(phoneticKeyboardType);
    }

    /**
     * Sets IM information for a specific field.
     *
     * <p>This method delegates to LimeDB.setImInfo() to store or update configuration
     * information in the imCode table. UI components should use this method instead of
     * directly accessing LimeDB.
     *
     * @param imCode    The IM code (e.g., LIME.DB_TABLE_PHONETIC, LIME.DB_TABLE_DAYI)
     * @param field The field name to set
     * @param value The value to store
     * @return
     */
    public boolean setImConfig(String imCode, String field, String value) {
        if (dbadapter == null) {
            Log.e(TAG, "setImInfo(): dbadapter is null");
            return false;
        }
        dbadapter.setImConfig(imCode, field, value);
        return false;
    }

    /**
     * Sets the keyboard assignment for an IM using string parameters.
     * 
     * <p>This method delegates to LimeDB.setIMKeyboard() to store keyboard
     * configuration in the im table. UI components should use this method instead
     * of directly accessing LimeDB.
     * 
     * @param im The IM code
     * @param value The keyboard description/name
     * @param keyboard The keyboard code
     */
    public void setIMKeyboard(String im, String value, String keyboard) {
        if (dbadapter == null) {
            Log.e(TAG, "setIMKeyboard(): dbadapter is null");
            return;
        }
        dbadapter.setIMConfigKeyboard(im, value, keyboard);
    }

    /**
     * Sets the keyboard assignment for an IM using a Keyboard object.
     * 
     * <p>This method delegates to LimeDB.setImKeyboard() to store keyboard
     * configuration in the im table. UI components should use this method instead
     * of directly accessing LimeDB.
     * 
     * @param imCode The IM imCode
     * @param keyboard The Keyboard object containing keyboard information
     */
    public void setIMKeyboard(String imCode, Keyboard keyboard) {
        if (dbadapter == null) {
            Log.e(TAG, "setIMKeyboard(): dbadapter is null");
            return;
        }
        dbadapter.setImConfigKeyboard(imCode, keyboard);
    }

    /**
     * Backs up user-learned records to a backup table.
     * 
     * <p>This method delegates to LimeDB.backupUserRecords() to create a backup table
     * containing user-learned records (score > 0). UI components should use this method
     * instead of directly accessing LimeDB.
     * 
     * @param table The table name to backup user records from
     */
    public void backupUserRecords(String table) {
        if (dbadapter == null) {
            Log.e(TAG, "backupUserRecords(): dbadapter is null");
            return;
        }
        dbadapter.backupUserRecords(table);
    }

    /**
     * Restores user-learned records from a backup table to the main table.
     * 
     * <p>This method delegates to LimeDB.restoreUserRecords() to restore user-learned
     * records from a backup table (typically named "{table}_user") back to the main
     * mapping table. UI components should use this method instead of directly accessing LimeDB.
     * 
     * <p>The method performs the following operations:
     * <ul>
     *   <li>Validates that the database adapter is available</li>
     *   <li>Delegates to LimeDB.restoreUserRecords() which validates the table name</li>
     *   <li>Retrieves all records from the backup table</li>
     *   <li>Restores each record to the main table using addOrUpdateMappingRecord</li>
     * </ul>
     * 
     * @param table The base table name to restore records to (e.g., "cj", "phonetic")
     * @return The number of records restored, or 0 if no records to restore or error
     */
    public int restoreUserRecords(String table) {
        if (dbadapter == null) {
            Log.e(TAG, "restoreUserRecords(): dbadapter is null");
            return 0;
        }
        
        try {
            return dbadapter.restoreUserRecords(table);
        } catch (Exception e) {
            Log.e(TAG, "restoreUserRecords(): Error restoring user records for table: " + table, e);
            return 0;
        }
    }

    /**
     * Gets a single record by ID.
     * 
     * <p>This method delegates to LimeDB.getRecord() to retrieve a record.
     * UI components should use this method instead of directly accessing LimeDB.
     * 
     * @param code The table name (code)
     * @param id The record ID
     * @return Record object, or null if not found or database error
     */
    public Record getRecord(String code, long id) {
        if (dbadapter == null) {
            Log.e(TAG, "getRecord(): dbadapter is null");
            return null;
        }
        return dbadapter.getRecord(code, id);
    }

    /**
     * Gets the count of records matching a query by word or code.
     * 
     * <p>This method delegates to LimeDB.countRecords() to get the count of matching records.
     * UI components should use this method instead of directly accessing LimeDB.
     * 
     * @param table The table name to query
     * @param curQuery The search query, or null/empty for all records
     * @param searchByCode If true, search by code; if false, search by word
     * @return The count of matching records, or 0 if database error
     */
    public int countRecordsByWordOrCode(String table, String curQuery, boolean searchByCode) {
        if(DEBUG)
            Log.i(TAG,"countRecordsByWordOrCode()");
        if (dbadapter == null) {
            Log.e(TAG, "countRecordsByWordOrCode(): dbadapter is null");
            return 0;
        }
        // Build WHERE clause for countRecords() with parameterized queries
        StringBuilder whereBuilder = new StringBuilder();
        List<String> whereArgsList = new ArrayList<>();

        if (curQuery != null && !curQuery.isEmpty()) {
            if (searchByCode) {
                whereBuilder.append(LIME.DB_COLUMN_CODE).append(" LIKE ? AND ");
                whereArgsList.add(curQuery + "%");
            } else {
                whereBuilder.append(LIME.DB_COLUMN_WORD).append(" LIKE ? AND ");
                whereArgsList.add("%" + curQuery + "%");
            }
        }
        whereBuilder.append("ifnull(").append(LIME.DB_COLUMN_WORD).append(", '') <> ''");

        String[] whereArgs = whereArgsList.isEmpty() ? null : whereArgsList.toArray(new String[0]);
        return dbadapter.countRecords(table, whereBuilder.toString(), whereArgs);
    }

    /**
     * Deletes a record from a table using a parameterized query.
     * 
     * <p>This method delegates to LimeDB.deleteRecord() to safely delete records.
     * UI components should use this method instead of directly accessing LimeDB.
     * 
     * @param table The table name
     * @param whereClause WHERE clause with "?" placeholders
     * @param whereArgs Arguments for the WHERE clause
     * @return Number of rows deleted, or 0 if error
     */
    public int deleteRecord(String table, String whereClause, String[] whereArgs) {
        if (dbadapter == null) {
            Log.e(TAG, "deleteRecord(): dbadapter is null");
            return 0;
        }
        int deleted = dbadapter.deleteRecord(table, whereClause, whereArgs);
        invalidateRelatedCacheForTable(table);
        return deleted;
    }

    /**
     * #161 follow-up: manual 關聯字管理 mutations go through the generic wrappers, so
     * any related-table write must flush the runtime related cache — otherwise a
     * keyboard that already queried the parent word keeps serving the stale list.
     * Whole-cache clear on purpose: delete-by-id does not know the pword here, and
     * the cache repopulates on the next lookup.
     */
    private static void invalidateRelatedCacheForTable(String table) {
        if (LIME.DB_TABLE_RELATED.equals(table) && relatedcache != null)
            relatedcache.clear();
    }

    /**
     * Adds or updates a mapping record in the database.
     * 
     * <p>This method delegates to LimeDB.addOrUpdateMappingRecord() to store or update
     * word mappings. UI components should use this method instead of directly accessing LimeDB.
     * 
     * @param table The table name
     * @param code The code
     * @param word The word
     * @param score The score
     */
    public void addOrUpdateMappingRecord(String table, String code, String word, int score) {
        if (dbadapter == null) {
            Log.e(TAG, "addOrUpdateMappingRecord(): dbadapter is null");
            return;
        }
        dbadapter.addOrUpdateMappingRecord(table, code, word, score);
    }

    /**
     * Adds a record to a table using ContentValues.
     * 
     * <p>This method delegates to LimeDB.addRecord() to safely insert records.
     * UI components should use this method instead of directly accessing LimeDB.
     * 
     * @param table The table name
     * @param values The ContentValues containing column values
     * @return The row ID of the newly inserted row, or -1 if error
     */
    public long addRecord(String table, ContentValues values) {
        if (dbadapter == null) {
            Log.e(TAG, "addRecord(): dbadapter is null");
            return -1;
        }
        long id = dbadapter.addRecord(table, values);
        invalidateRelatedCacheForTable(table);
        return id;
    }

    /**
     * Counts the total number of records in the specified table.
     * 
     * <p>This method delegates to LimeDB.countRecords() to get the count of records.
     * Filters out records with null/empty values to match getRecords() behavior.
     * UI components should use this method instead of directly accessing LimeDB.
     * 
     * @param table The table name to count records from
     * @return The number of records in the table (excluding null/empty key values), or 0 if error or empty
     */
    public int countRecords(String table) {
        if (dbadapter == null) {
            Log.e(TAG, "countRecords(): dbadapter is null");
            return 0;
        }
        
        if (LIME.DB_TABLE_RELATED.equals(table) && dbadapter.keepsPairsInCore()) return dbadapter.countRelatedForManagement(null);
        // Apply table-specific filters to match getRecords behavior
        String whereClause = null;
        if (LIME.DB_TABLE_RELATED.equals(table)) {
            // For related table: exclude null/empty pword or cword
            whereClause = "ifnull(" + LIME.DB_RELATED_COLUMN_PWORD + ", '') <> '' AND ifnull(" + LIME.DB_RELATED_COLUMN_CWORD + ", '') <> ''";
        } else {
            // For IM tables: exclude null/empty word
            whereClause = "ifnull(" + LIME.DB_COLUMN_WORD + ", '') <> ''";
        }
        
        return dbadapter.countRecords(table, whereClause, null);
    }

    /** See {@link LimeDB#updateOf}. */
    public int updateOf(String table) {
        return dbadapter == null ? 0 : dbadapter.updateOf(table);
    }

    /** See {@link LimeDB#clearWithoutLearned}. */
    public void clearWithoutLearned(String table) {
        if (dbadapter != null) dbadapter.clearWithoutLearned(table);
    }

    /** See {@link LimeDB#movePicks}. */
    public boolean movePicks(String table, String oldCode, String oldWord, String code, String word) {
        return dbadapter != null && dbadapter.movePicks(table, oldCode, oldWord, code, word);
    }

    /**
     * Clears a mapping table by deleting all records and clearing the cache.
     * 
     * <p>This method delegates to LimeDB.resetMapping() to safely delete all records from
     * the specified table and reset the cache. UI components should use this method
     * instead of directly accessing LimeDB.
     * 
     * <p>The method performs the following operations:
     * <ul>
     *   <li>Validates that the database adapter is available</li>
     *   <li>Delegates to LimeDB.resetMapping() which validates the table name</li>
     *   <li>Deletes all records from the specified table</li>
     *   <li>Resets the SearchServer cache to ensure consistency</li>
     * </ul>
     * 
     * <p>If the database adapter is null or the table name is invalid, the method
     * will log an error and return without performing any operations.
     * 
     * @param table The table name to clear (must be valid according to LimeDB.isValidTableName())
     * @throws IllegalArgumentException if table name is null or empty (propagated from LimeDB)
     */
    public void clearTable(String table) {
        if (dbadapter == null) {
            Log.e(TAG, "clearTable(): dbadapter is null");
            return;
        }
        
        try {
            dbadapter.clearTable(table);
        } catch (IllegalArgumentException e) {
            Log.e(TAG, "clearTable(): Invalid table name: " + table, e);
            throw e;
        } catch (Exception e) {
            Log.e(TAG, "clearTable(): Error clearing table: " + table, e);
        }
    }

    /**
     * Resets the SearchServer cache.
     * 
     * <p>This method delegates to LimeDB.resetCache() to clear the cache maintained
     * by SearchServer. UI components should use this method instead of directly
     * accessing LimeDB.
     */
    public void resetCache() {
        if (dbadapter == null) {
            Log.e(TAG, "resetCache(): dbadapter is null");
            return;
        }
        dbadapter.resetCache();
    }

    /**
     * Checks and updates phonetic keyboard settings consistency between preferences and database.
     * 
     * <p>This method delegates to LimeDB.checkPhoneticKeyboardSetting() to ensure that the
     * keyboard configuration stored in the database matches the user's preference setting.
     * It handles different phonetic keyboard types (hsu, eten26, eten, standard).
     * 
     * <p>UI components should use this method instead of directly accessing LimeDB.
     */
    public void checkPhoneticKeyboardSetting() {
        if (dbadapter == null) {
            Log.e(TAG, "checkPhoneticKeyboardSetting(): dbadapter is null");
            return;
        }
        dbadapter.checkPhoneticKeyboardSetting();
    }

    /**
     * Checks if a backup table exists and has records.
     * 
     * <p>This method delegates to LimeDB.checkBackuptable() to check if user data
     * backup exists. UI components should use this method instead of directly accessing LimeDB.
     * 
     * @param table The base table name to check backup for
     * @return true if backup table exists and has records, false otherwise
     */
    public boolean checkBackupTable(String table) {
        if (dbadapter == null) {
            Log.e(TAG, "checkBackuptable(): dbadapter is null");
            return false;
        }
        return dbadapter.checkBackupTable(table);
    }

    /**
     * Gets all records from a backup table.
     * 
     * <p>This method delegates to LimeDB.getBackupTableRecords() to retrieve backup records.
     * UI components should use this method instead of directly accessing LimeDB.
     * 
     * @param backupTableName The backup table name (must end with "_user", e.g., "cj_user")
     * @return Cursor with all records from the backup table, or null if invalid or error
     */
    public android.database.Cursor getBackupTableRecords(String backupTableName) {
        if (dbadapter == null) {
            Log.e(TAG, "getBackupTableRecords(): dbadapter is null");
            return null;
        }
        return dbadapter.getBackupTableRecords(backupTableName);
    }

    /**
     * Removes IM information for a specific field.
     * 
     * <p>This method delegates to LimeDB.removeImInfo() to delete configuration information.
     * UI components should use this method instead of directly accessing LimeDB.
     * 
     * @param im The IM code
     * @param field The field name to remove
     */
    public void removeImInfo(String im, String field) {
        if (dbadapter == null) {
            Log.e(TAG, "removeImInfo(): dbadapter is null");
            return;
        }
        dbadapter.removeImConfig(im, field);
    }

    /**
     * Resets all IM information for a specific IM.
     * 
     * <p>This method delegates to LimeDB.resetImInfo() to clear all configuration
     * information for an IM. UI components should use this method instead of
     * directly accessing LimeDB.
     * 
     * @param imCode The IM code to reset
     */
    public void resetImConfig(String imCode) {
        if (dbadapter == null) {
            Log.e(TAG, "resetImInfo(): dbadapter is null");
            return;
        }
        dbadapter.resetImConfig(imCode);
    }

    /**
     * Gets keyboard information for a specific field.
     * 
     * <p>This method delegates to LimeDB.getKeyboardInfo() to retrieve keyboard
     * configuration information. UI components should use this method instead of
     * directly accessing LimeDB.
     * 
     * @param keyboardCode The keyboard code (e.g., "lime", "limenum")
     * @param field The field name to retrieve
     * @return The field value, or null if not found or database error
     */
    public String getKeyboardInfo(String keyboardCode, String field) {
        if (dbadapter == null) {
            Log.e(TAG, "getKeyboardInfo(): dbadapter is null");
            return null;
        }
        return dbadapter.getKeyboardInfo(keyboardCode, field);
    }


    /**
     * Gets keyboard object information for a specific keyboard code.
     * 
     * <p>This method delegates to LimeDB.getKeyboardConfig() to retrieve keyboard
     * configuration including layout definitions. UI components should use this
     * method instead of directly accessing LimeDB.
     * 
     * @param keyboard The keyboard code (e.g., "lime", "limenum", "wb", "hs")
     * @return KeyboardObj with keyboard information, or null if not found or database error
     */
    public Keyboard getKeyboardConfig(String keyboard) {
        if (dbadapter == null) {
            Log.e(TAG, "getKeyboardConfig(): dbadapter is null");
            return null;
        }
        return dbadapter.getKeyboardConfig(keyboard);
    }

    /**
     * Loads records from a table with optional filtering and pagination.
     * 
     * <p>This method delegates to LimeDB.getRecords() to retrieve records.
     * UI components should use this method instead of directly accessing LimeDB.
     * 
     * @param code The table name (code)
     * @param query The search query, or null/empty for all records
     * @param searchByCode If true, search by code; if false, search by word
     * @param maximum Maximum number of records to return (0 for no limit)
     * @param offset Number of records to skip (0 for no offset)
     * @return List of Record objects, or empty list if error
     */
    public List<Record> getRecords(String code, String query, boolean searchByCode, int maximum, int offset) {
        if (dbadapter == null) {
            Log.e(TAG, "getRecords(): dbadapter is null");
            return new ArrayList<>();
        }
        return dbadapter.getRecordList(code, query, searchByCode, maximum, offset);
    }


    /**
     * Gets the count of related phrase records for a parent word.
     * 
     * <p>This method delegates to LimeDB.countRecords() to get the count of related phrases.
     * UI components should use this method instead of directly accessing LimeDB.
     * 
     * @param pword The parent word to count related phrases for
     * @return The count of related phrases, or 0 if database error or not found
     */
    public int countRecordsRelated(String pword) {
        if (dbadapter == null) {
            Log.e(TAG, "countRecords(): dbadapter is null");
            return 0;
        }
        if (dbadapter.keepsPairsInCore()) return dbadapter.countRelatedForManagement(pword);
        // Build WHERE clause for related table
        StringBuilder whereBuilder = new StringBuilder();
        List<String> whereArgsList = new ArrayList<>();
        
        String cword = "";
        if (pword != null && !pword.isEmpty() && pword.codePointCount(0, pword.length()) > 1) {
            int end = pword.offsetByCodePoints(0, 1);
            cword = pword.substring(end);
            pword = pword.substring(0, end);
        }
        
        if (pword != null && !pword.isEmpty()) {
            whereBuilder.append(LIME.DB_RELATED_COLUMN_PWORD).append(" = ? AND ");
            whereArgsList.add(pword);
        }
        if (!cword.isEmpty()) {
            whereBuilder.append(LIME.DB_RELATED_COLUMN_CWORD).append(" LIKE ? AND ");
            whereArgsList.add(cword + "%");
        }
        
        whereBuilder.append("ifnull(").append(LIME.DB_RELATED_COLUMN_CWORD).append(", '') <> ''");
        
        String[] whereArgs = whereArgsList.isEmpty() ? null : whereArgsList.toArray(new String[0]);
        return dbadapter.countRecords(LIME.DB_TABLE_RELATED, whereBuilder.toString(), whereArgs);
    }

    /** @return true if the table has this word with this code */
    public boolean hasRecord(String table, String code, String word) {
        return dbadapter != null && dbadapter.countRecords(table, LIME.DB_COLUMN_CODE + " = ? AND " + LIME.DB_COLUMN_WORD + " = ?",
                new String[]{code, word}) > 0;
    }

    /**
     * Checks if a related phrase exists.
     * 
     * <p>This method delegates to LimeDB.countRecords() to check for related phrase existence.
     * UI components should use this method instead of directly accessing LimeDB.
     * 
     * @param pword The parent word (must not be null or empty)
     * @param cword The child word (must not be null or empty)
     * @return true if related phrase exists, false otherwise
     */
    public boolean hasRelated(String pword, String cword) {
        if (dbadapter == null) {
            Log.e(TAG, "hasRelated(): dbadapter is null");
            return false;
        }
        if (dbadapter.keepsPairsInCore()) {
            for (Related one : dbadapter.getRelated(pword + cword, 0, 0)) if (pword.equals(one.getPword()) && cword.equals(one.getCword())) return true;
            return false;
        }
        // Build WHERE clause for related table
        StringBuilder whereBuilder = new StringBuilder();
        List<String> whereArgsList = new ArrayList<>();
        
        if (pword != null && !pword.isEmpty()) {
            whereBuilder.append(LIME.DB_RELATED_COLUMN_PWORD).append(" = ? AND ");
            whereArgsList.add(pword);
        }
        if (cword != null && !cword.isEmpty()) {
            whereBuilder.append(LIME.DB_RELATED_COLUMN_CWORD).append(" = ?");
            whereArgsList.add(cword);
        } else {
            whereBuilder.append(LIME.DB_RELATED_COLUMN_CWORD).append(" IS NULL");
        }
        
        String[] whereArgs = whereArgsList.isEmpty() ? null : whereArgsList.toArray(new String[0]);
        int count = dbadapter.countRecords(LIME.DB_TABLE_RELATED, whereBuilder.toString(), whereArgs);
        return count > 0;
    }

    /**
     * Updates records in a table using parameterized queries.
     * 
     * <p>This method delegates to LimeDB.updateRecord() to safely update records.
     * UI components should use this method instead of directly accessing LimeDB.
     * 
     * @param table The table name
     * @param values The values to update
     * @param whereClause WHERE clause with "?" placeholders
     * @param whereArgs Arguments for the WHERE clause
     * @return Number of rows updated, or -1 if error
     */
    public int updateRecord(String table, android.content.ContentValues values, String whereClause, String[] whereArgs) {
        if (dbadapter == null) {
            Log.e(TAG, "updateRecord(): dbadapter is null");
            return -1;
        }
        int updated = dbadapter.updateRecord(table, values, whereClause, whereArgs);
        invalidateRelatedCacheForTable(table);
        if (updated > 0
                && LIME.DB_TABLE_IM.equals(table)
                && values != null
                && values.containsKey(LIME.DB_IM_COLUMN_DISABLE)
                && mLIMEPref != null) {
            mLIMEPref.resetStartupConfigVersion();
        }
        return updated;
    }


    /**
     * Gets related phrase records with optional filtering and pagination.
     * 
     * <p>This method delegates to LimeDB.getRelated() to retrieve related phrase records.
     * UI components should use this method instead of directly accessing LimeDB.
     * 
     * @param pword The parent word to search for, or null/empty for all
     * @param maximum Maximum number of records to return (0 for no limit)
     * @param offset Number of records to skip (0 for no offset)
     * @return List of Related objects, or empty list if error
     */
    public List<Related> getRelatedByWord(String pword, int maximum, int offset) {
        if (dbadapter == null) {
            Log.e(TAG, "getRelatedByWord(): dbadapter is null");
            return new ArrayList<>();
        }
        return dbadapter.getRelated(pword, maximum, offset);
    }

    public List<Related> searchRelatedForManagement(String query, int maximum, int offset) {
        if (dbadapter == null) return new ArrayList<>();
        return dbadapter.searchRelatedForManagement(query, maximum, offset);
    }

    /** The pairs of the user are in lime-core, and not in the table {@code related}. Then use {@link #addPair} and {@link #removePair}. */
    public boolean keepsPairsInCore() {
        return dbadapter != null && dbadapter.keepsPairsInCore();
    }

    public boolean addPair(String first, String second) {
        boolean done = dbadapter != null && dbadapter.addPair(first, second);
        invalidateRelatedCacheForTable(LIME.DB_TABLE_RELATED);
        return done;
    }

    public boolean removePair(String first, String second) {
        boolean done = dbadapter != null && dbadapter.removePair(first, second);
        invalidateRelatedCacheForTable(LIME.DB_TABLE_RELATED);
        return done;
    }

    /** See {@link LimeDB#movePair}. */
    public boolean movePair(String oldFirst, String oldSecond, String first, String second) {
        boolean done = dbadapter != null && dbadapter.movePair(oldFirst, oldSecond, first, second);
        invalidateRelatedCacheForTable(LIME.DB_TABLE_RELATED);
        return done;
    }

    public int countRelatedForManagement(String query) {
        if (dbadapter == null) return 0;
        return dbadapter.countRelatedForManagement(query);
    }

    /**
     * Gets a list of IM information records for a specific IM code.
     * 
     * <p>This method delegates to LimeDB.getImList() to retrieve IM information.
     * UI components should use this method instead of directly accessing LimeDB.
     *
     * @param code The IM code to retrieve information for
     * @return List of Im objects, or null if database error
     */
    public List<ImConfig> getImAllConfigList(String code) {
        if (dbadapter == null) {
            Log.e(TAG, "getImList(): dbadapter is null");
            return null;
        }
        return dbadapter.getImConfigList(code, null);
    }

    /**
     * Validates if a table name is valid according to LimeDB whitelist.
     * 
     * <p>This method delegates to LimeDB.isValidTableName() to validate table names.
     * UI components should use this method instead of directly accessing LimeDB.
     * 
     * @param tableName The table name to validate
     * @return true if the table name is valid, false otherwise
     */
    public boolean isValidTableName(String tableName) {
        if (dbadapter == null) {
            Log.e(TAG, "isValidTableName(): dbadapter is null");
            return false;
        }
        return dbadapter.isValidTableName(tableName);
    }

}

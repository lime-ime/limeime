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
import android.os.RemoteException;
import android.util.Log;
import android.util.Pair;
import android.widget.Toast;

import org.limeime.data.ImConfig;
import org.limeime.data.Keyboard;
import org.limeime.data.Mapping;
import org.limeime.data.Record;
import org.limeime.data.Related;
import org.limeime.global.LIME;
import org.limeime.global.LIMEPreferenceManager;
import org.limeime.global.LIMEUtilities;
import org.limeime.limedb.LimeDB;
import org.limeime.ui.LIMESettings;

import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.Arrays;
import java.util.HashSet;
import java.util.IdentityHashMap;
import java.util.LinkedList;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Stack;
import java.util.concurrent.ConcurrentHashMap;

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
    
    // Score Thresholds
    private static final int MIN_SCORE_THRESHOLD = 120; // Minimum score threshold for search results
    private static final int MAX_SCORE_THRESHOLD = 200; // Maximum score threshold for search results
    private static final int SCORE_ADJUSTMENT_INCREMENT = 50; // Score adjustment increment
    private static final int CODE_LENGTH_BONUS_MULTIPLIER = 30; // Multiplier for code length bonus calculation

    private static int codePointLength(String text) {
        return text == null ? 0 : text.codePointCount(0, text.length());
    }

    private static String codePointSubstring(String text, int beginCodePoint, int endCodePoint) {
        int begin = text.offsetByCodePoints(0, beginCodePoint);
        int end = text.offsetByCodePoints(0, endCodePoint);
        return text.substring(begin, end);
    }

    private static String[] splitLeadingCodePoint(String text) {
        if (text == null || text.isEmpty()) {
            return new String[]{text, ""};
        }
        int end = text.offsetByCodePoints(0, 1);
        return new String[]{text.substring(0, end), text.substring(end)};
    }

    private static String[] splitRelatedPhraseTail(String phrase, int cwordCodePointCount) {
        int phraseCodePointLength = codePointLength(phrase);
        int pwordStart = phraseCodePointLength - cwordCodePointCount - 1;
        int cwordStart = phraseCodePointLength - cwordCodePointCount;
        return new String[]{
                codePointSubstring(phrase, pwordStart, cwordStart),
                codePointSubstring(phrase, cwordStart, phraseCodePointLength)
        };
    }

    /** A phrase of the words that are typed already and the word for the remaining keys. */
    private static final class BuiltPhrase {
        final String word;
        final Mapping last;
        /** What the related table knows of the phrase: 2 all of it, 1 only its tail, 0 nothing. */
        int known;
        Mapping related;

        BuiltPhrase(String previous, Mapping last) {
            this.word = previous + last.getWord();
            this.last = last;
            int length = codePointLength(word);
            // Up to four characters: 1-3, 1-2, 1-1.
            for (int k = Math.min(length - 1, 3); k > 0 && related == null; k--) {
                String[] words = splitRelatedPhraseTail(word, k);
                related = dbadapter.isRelatedPhraseExist(words[0], words[1]);
                if (related != null) known = k == length - 1 ? 2 : 1;
            }
        }

        boolean isBetterKnownThan(BuiltPhrase other) {
            if (known != other.known) return known > other.known;
            return known > 0 && related.getBasescore() > other.related.getBasescore();
        }
    }

    /**
     * The first word for the remaining keys goes on with the phrase. If other words have the same scores, the scores do
     * not say which one is meant. Then the related table decides: 工作, not 工做. If it knows none, the first one stays.
     */
    private static BuiltPhrase buildPhrase(String previous, List<Mapping> rows) {
        Mapping first = rows.get(0);
        BuiltPhrase best = new BuiltPhrase(previous, first);
        for (Mapping row : rows.subList(1, rows.size())) {
            if (!row.isExactMatchToCodeRecord() || row.getScore() != first.getScore() || row.getBasescore() != first.getBasescore()
                    || row.getWord().length() != first.getWord().length()) continue;
            BuiltPhrase other = new BuiltPhrase(previous, row);
            if (other.isBetterKnownThan(best)) best = other;
        }
        return best;
    }

    //Jeremy '12,5,1 shared single LIMEDB object
    //Jeremy '12,4,6 Combine updatedb and quierydb into db,
    //Jeremy '12,4,7 move db open/close back to LimeDB

    //Jeremy '12,6,9 make run-time suggestion phrase
    private static final boolean doRunTimeSuggestion = true;

    private static List<Mapping> scorelist = Collections.synchronizedList(new ArrayList<>());

    //Jeremy '15,6,2 preserve the exact match mapping with the code user typed.
    /**
     * The phrase that LIME builds. {@link #initialCache} can replace both lists while another thread uses them, so take
     * a list once and work on that one. If you need both, take the stack first: initialCache replaces it last.
     */
    protected static volatile List<List<Pair<Mapping, String>>> suggestionLoL;
    protected static volatile Stack<Pair<Mapping, String>> bestSuggestionStack;
    /** The place of each chain when its characters came from the table. See {@link #inTableOrder}. */
    private static final Map<String, Integer> chainOrder = new HashMap<>();
    protected static String lastCode; // preserved the last code queried from LIMEService
    private static String lastTyped; // The same input with every typed space.

    //Jeremy '15,6,21
    private static int maxCodeLength = 4;

    private static boolean mResetCache;

    private static List<List<Mapping>> LDPhraseListArray = null;
    private static List<Mapping> LDPhraseList = null;

    private static String tablename = "";

    private LIMEPreferenceManager mLIMEPref;

    private static boolean isPhysicalKeyboardPressed; // Sync to LIMEService and LIMEDB
    //Jeremy '11,6,10
    private static boolean hasNumberMapping;
    private static boolean hasSymbolMapping;

    //Jeremy '11,6,6
    private final Map<String, String> selKeyMap = new ConcurrentHashMap<>();

    private static ConcurrentHashMap<String, List<Mapping>> cache = null;
    private static ConcurrentHashMap<String, List<Mapping>> engcache = null;
    private static ConcurrentHashMap<String, List<Mapping>> emojicache = null;
    // Related-phrase cache (closes the 2015 TODO), keyed "I|word" / "F|word" per
    // two-stage fetch; invalidated on related learning — mirrors iOS relatedCache.
    private static ConcurrentHashMap<String, List<Mapping>> relatedcache = null;
    private static List<List<String>> emojiCategoryPagesCache = null;
    private static ConcurrentHashMap<String, String> keynamecache = null;
    /**
     * Store the mapping of typing code and mapped code from getMappingByCode on db  Jeremy '12,6,5
     */
    private static ConcurrentHashMap<String, List<String>> coderemapcache = null;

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
     * This updates the database adapter and optionally triggers a cache prefetch for better performance.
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
        // A query that sees the new database table under the old name must not keep its result.
        synchronized (CACHE_LOCK) {
            tableSwitches++;
        }
        try {
            dbadapter.setTableName(table);
            tablename = table;
        } finally {
            synchronized (CACHE_LOCK) {
                tableSwitches--;
                cacheGeneration++;
            }
        }
        if (changed && suggestionLoL != null) clearRunTimeSuggestion(false);
        hasNumberMapping = numberMapping;
        hasSymbolMapping = symbolMapping;

        //run prefetch on first keys thread to feed the data into cache first for better response on large table.  Jeremy '15, 6,7
        if (cache.get(cacheKey("a")) == null) {  // no cache records present. do prefetch now.  '15,6,7
            prefetchCache(numberMapping, symbolMapping);
        }

        //Jeremy '15,6,21 set max code length
        maxCodeLength = tablename.startsWith(LIME.DB_TABLE_CJ) ? 5 : 4;
    }

    public void setSymbolMapping(boolean symbolMapping) {
        hasSymbolMapping = symbolMapping;
    }

    private static Thread prefetchThread;
    private static Thread emojiPreloadThread;

    /**
     * Prefetches common mappings into the cache to improve initial response time.
     * <p>
     * Runs in a background thread.
     *
     * @param numberMapping Whether to prefetch number mappings.
     * @param symbolMapping Whether to prefetch symbol mappings.
     */
    private void prefetchCache(boolean numberMapping, boolean symbolMapping) {
        if(DEBUG)
            Log.i(TAG, "prefetchCache() on table :" + tablename);

        StringBuilder keysBuilder = new StringBuilder("abcdefghijklmnopqrstuvwxyz");
        if (numberMapping)
            keysBuilder.append("01234567890");
        if (symbolMapping)
            keysBuilder.append(",./;");
        final String finalKeys = keysBuilder.toString();

        if (prefetchThread != null && prefetchThread.isAlive()) return;

        prefetchThread = new Thread() {
            public void run() {
                long startime = System.currentTimeMillis();
                for (int i = 0; i < finalKeys.length(); i++) {
                    String key = finalKeys.substring(i, i + 1);
                    try {
                        //bypass run-time suggestion for prefetch queries
                        getMappingByCode(key, true, false, true);
                    } catch (RemoteException e) {
                        Log.e(TAG, "Error in search operation", e);
                    }
                }
                Log.i(TAG, "prefetchCache() on table :" + tablename + " finished.  Elapsed time = "
                        + (System.currentTimeMillis() - startime) + " ms.");
            }
        };
        prefetchThread.start();

    }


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
            LIMEUtilities.showNotification(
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
     * Generates a unique cache key for a given code.
     * <p>
     * The key depends on the keyboard type (physical/virtual) and table name to avoid collisions.
     *
     * @param code The input code.
     * @return A unique string key for the cache.
     */
    private String cacheKey(String code) {
        return cacheKey(code, tablename);
    }

    private String cacheKey(String code, String table) {
        // Snapshot non-volatile fields — teardown/reinit on other threads can null
        // them between the check below and later reads, causing NPE in orphan
        // prefetch threads during test process shutdown.
        LIMEPreferenceManager pref = mLIMEPref;
        LimeDB db = dbadapter;
        if (pref == null || db == null) {
            Log.e(TAG, "cacheKey() mLIMEPref or dbadapter is null");
            return "";
        }
        //Jeremy '11,6,17 Separate physical keyboard cache with keyboardtype
        // table|physical keyboard|phonetic layout|typed code, so that evictLearned can read the parts.
        return table + "|" + (isPhysicalKeyboardPressed ? pref.getPhysicalKeyboardType() : "") + "|"
                + (table.equals(LIME.DB_TABLE_PHONETIC) ? pref.getPhoneticKeyboardType() : "") + "|" + code;
    }

    /** Guards the check and the write of a query result against an eviction or a table switch in between. */
    private static final Object CACHE_LOCK = new Object();
    private static int cacheGeneration;
    private static int tableSwitches;

    private static int cacheGeneration() {
        synchronized (CACHE_LOCK) {
            return cacheGeneration;
        }
    }

    /** Keeps a result only if nothing was learned and no table was switched since its query started. */
    private static void cacheIfCurrent(String key, List<Mapping> rows, int generation) {
        synchronized (CACHE_LOCK) {
            if (generation == cacheGeneration && tableSwitches == 0) cache.put(key, rows);
        }
    }

    /**
     * A new row can belong to the list of any spelling: 你好 with sucl is found with su3cl3, sucl3 or nehz3.
     * So every list of its table goes, except single keys that start other codes.
     */
    private void evictLearned(String code, String table) {
        evictLearned(Collections.singletonList(code), table);
    }

    private void evictLearned(List<String> codes, String table) {
        LimeDB db = dbadapter;
        LIMEPreferenceManager pref = mLIMEPref;
        if (db == null || pref == null) return;
        boolean canRemap = table.equals(tablename) && !LimeDB.isCodeDualMapped();
        String layout = table.equals(LIME.DB_TABLE_PHONETIC) ? pref.getPhoneticKeyboardType() : "";
        synchronized (CACHE_LOCK) {
            cacheGeneration++;
            for (String key : cache.keySet()) {
                String[] parts = key.split("\\|", 4);
                if (parts.length < 4 || !parts[0].equals(table)) continue;
                if (parts[3].length() == 1 && canRemap && parts[2].equals(layout)) {
                    String typed = db.preProcessingRemappingCode(parts[3]).toLowerCase(Locale.US);
                    boolean affected = false;
                    for (String code : codes) affected |= code.startsWith(typed);
                    if (!affected) continue;
                }
                cache.remove(key);
            }
        }
    }


    /**
     * Clears the runtime suggestion history.
     *
     * @param abandonSuggestion true if the suggestion process should be abandoned.
     */
    /** A later chain wins a tie with earlier chains, but not with a phrase of its own. */
    private static boolean isBetter(int score, int highest, boolean tieWins) {
        return score > highest || (tieWins && score == highest);
    }

    // synchronized: mutates suggestionLoL/bestSuggestionStack, which makeRunTimeSuggestion
    // iterates under the same instance monitor from an overlapping query thread — an
    // unlocked clear here raced it into ConcurrentModificationException (Vitals, v6.1.30).
    protected synchronized void clearRunTimeSuggestion(boolean abandonSuggestion)
    {
        for (List<Pair<Mapping, String>> suggestList : suggestionLoL) {
            suggestList.clear();
        }
        suggestionLoL.clear();
        chainOrder.clear();
        if (bestSuggestionStack != null) bestSuggestionStack.clear();
        String lastConfirmedBestSuggestion = null;
        abandonPhraseSuggestion =abandonSuggestion;
    }

    /** The last characters of the chain that came from the table, with their keys. */
    private static String chainStart(List<Pair<Mapping, String>> chain) {
        String start = "";
        for (Pair<Mapping, String> p : chain) {
            if (!p.first.isRuntimeBuiltPhraseRecord()) start = p.second + "\n" + p.first.getWord();
        }
        return start;
    }

    /**
     * The chains in the order that they had when their characters came from the table, the best one last. The best chain
     * of the key before can stand elsewhere: 共 is last after ㄍㄨㄥ ㄗㄨ, because the related table knows 共組. That says
     * nothing about the next key, so 工做 still comes before 共做.
     */
    private static List<List<Pair<Mapping, String>>> inTableOrder(List<List<Pair<Mapping, String>>> chains) {
        Map<List<Pair<Mapping, String>>, Integer> places = new IdentityHashMap<>();
        for (List<Pair<Mapping, String>> chain : chains) {
            Integer place = chainOrder.get(chainStart(chain));
            places.put(chain, place == null ? -1 : place);
        }
        List<List<Pair<Mapping, String>>> sorted = new LinkedList<>(chains);
        Collections.sort(sorted, (a, b) -> places.get(a).compareTo(places.get(b)));
        return sorted;
    }

    /** A search for the input before a pick can end after the pick. Its chains do not belong to the rest. */
    private static void dropOtherChains(String code) {
        if (suggestionLoL == null || bestSuggestionStack == null) return;
        for (List<Pair<Mapping, String>> chain : suggestionLoL) chain.removeIf(p -> !code.startsWith(p.second));
        suggestionLoL.removeIf(List::isEmpty);
        bestSuggestionStack.removeIf(p -> !code.startsWith(p.second));
    }

    /**
     * The best built phrase with its keys, or null. The search in the background after a pick reads it without the
     * lock of this class, while the keyboard can clear the stack. A Stack locks itself, so the two steps are one here.
     */
    private static Pair<Mapping, String> bestPair() {
        Stack<Pair<Mapping, String>> stack = bestSuggestionStack;
        if (stack == null) return null;
        synchronized (stack) {
            return stack.isEmpty() ? null : stack.lastElement();
        }
    }

    private static final boolean dumpRunTimeSuggestion = false;

    /**
     * Generates runtime phrase suggestions based on the current input code.
     * <p>
     * This method analyzes the input code and the list of exact matches to dynamically construct
     * phrase suggestions. It handles incremental updates, maintaining a history of suggestions
     * in {@code suggestionLoL} to support efficient updates when new characters are added or removed
     * (backspace).
     * <p>
     * It attempts to combine previous best suggestions with new exact matches for the remaining
     * code segment to form longer phrases, validating them against the related words table and
     * calculating scores to prioritize the most likely candidates.
     *
     * @param code                   The current full input code sequence.
     * @param completeCodeResultList A list of mappings that exactly match the current code (or parts of it).
     */
    protected synchronized void makeRunTimeSuggestion(String code, List<Mapping> completeCodeResultList) {
        makeRunTimeSuggestion(code, dbadapter == null ? code : dbadapter.searchKeys(code), completeCodeResultList);
    }

    /** The chains use {@code code}, the keys of {@link LimeDB#searchKeys}. A phrase carries the typed keys. */
    private synchronized void makeRunTimeSuggestion(String typed, String code, List<Mapping> completeCodeResultList) {
        // After a reset during this search, the rest of it works on the old lists, and nobody reads them.
        final Stack<Pair<Mapping, String>> bestSuggestionStack = SearchServer.bestSuggestionStack;
        final List<List<Pair<Mapping, String>>> suggestionLoL = SearchServer.suggestionLoL;
        // Fast typing can skip the search for a first tone. Only its chain can go on, so it is built now.
        int end = code.replaceAll(" +$", "").lastIndexOf(' ') + 1;
        if (end > 0 && suggestionLoL != null
                && suggestionLoL.stream().allMatch(chain -> chain.stream().allMatch(p -> p.second.length() < end || !code.startsWith(p.second)))) {
            String start = code.substring(0, end);
            if (dbadapter.searchKeys(start).endsWith(" ")) {
                int typedEnd = 0;
                for (int i = 0; i < end; typedEnd++) if (typed.charAt(typedEnd) == start.charAt(i)) i++;
                makeRunTimeSuggestion(typed.substring(0, typedEnd), start, getMappingByCodeFromCacheOrDB(start, false));
            }
        }
        // Only a space that is no tone, or the same tone again, came or went, so the phrases stay.
        boolean sameKeys = code.equals(lastCode) && !typed.equals(lastTyped) && suggestionLoL != null && !suggestionLoL.isEmpty();
        lastTyped = typed;
        if (sameKeys) return;
        final String phraseCode = code.endsWith(" ") ? typed : typed.replaceAll(" +$", "");

        // Front characters can stand between the exact rows.
        if (completeCodeResultList != null && !completeCodeResultList.isEmpty()
                && completeCodeResultList.get(0).isExactMatchToCodeRecord()) {
            List<Mapping> exact = new ArrayList<>();
            for (Mapping mapping : completeCodeResultList) if (mapping.isExactMatchToCodeRecord()) exact.add(mapping);
            completeCodeResultList = exact;
        }

        long startTime=0;
        if (DEBUG || dumpRunTimeSuggestion) {
            Log.i(TAG, "makeRunTimeSuggestion() code = " + code);
            startTime = System.currentTimeMillis();
        }
        //check if the composing is start over or user pressed backspace
        if (suggestionLoL != null && !suggestionLoL.isEmpty()) {
            // code is start over, clear the stack.  The composition is start over.   Jeremy'15,6,4.
            if (code.length() == 1) {
                clearRunTimeSuggestion(false);

            } else if (code.length() == lastCode.length() - 1) {  //user press backspace.
                for (List<Pair<Mapping, String>> suggestList : suggestionLoL) {
                    //check the last element in each list
                    if (!suggestList.isEmpty() && suggestList.get(suggestList.size() - 1).second.equals(lastCode)) {
                        suggestList.remove(suggestList.size() - 1);
                    }
                }
                //remove best suggestion stack last element if last element is with lastCode
                if (bestSuggestionStack != null && !bestSuggestionStack.isEmpty() && bestSuggestionStack.lastElement().second.equals(lastCode)) {
                    bestSuggestionStack.pop();
                }
                // If nothing remains at the current depth, clear runtime state to avoid stale suggestions
                if (suggestionLoL.stream().allMatch(List::isEmpty) && bestSuggestionStack != null) {
                    bestSuggestionStack.clear();
                }
            }

        }
        lastCode = code;
        dropOtherChains(code);


        if (DEBUG || dumpRunTimeSuggestion)
            Log.i(TAG, "makeRunTimeSuggestion(): Finish checking for the composing is start over or user pressed backspace. Time elapsed  = " + (System.currentTimeMillis() - startTime) );


            //15,6,8  Jeremy. Check exact match records first.
        if (completeCodeResultList != null && !completeCodeResultList.isEmpty() && completeCodeResultList.get(0).isExactMatchToCodeRecord()) {
            Mapping exactMatchMapping;
            int k = 0, highestScore = 0, initialSize = suggestionLoL.size(), highestScoreIndex = initialSize;
            List<List<Pair<Mapping, String>>> suggestLoLSnapshot = null;
            do {
                exactMatchMapping = new Mapping(completeCodeResultList.get(k));
                int score = exactMatchMapping.getBasescore();
                if (score < MIN_SCORE_THRESHOLD) {
                    score = MIN_SCORE_THRESHOLD;
                } else if (score > MAX_SCORE_THRESHOLD) {
                    score = MAX_SCORE_THRESHOLD;
                }
                int codeLenBonus = exactMatchMapping.getCode().length() / exactMatchMapping.getWord().length() * CODE_LENGTH_BONUS_MULTIPLIER;
                int newScore = score + codeLenBonus;

                exactMatchMapping.setBasescore(newScore * exactMatchMapping.getWord().length());

                if (DEBUG || dumpRunTimeSuggestion)
                    Log.i(TAG, "makeRunTimeSuggestion() complete code = " + code +
                            ", got exact match  = " + exactMatchMapping.getWord()
                            + " score =" + exactMatchMapping.getScore() + ", bases core=" + exactMatchMapping.getBasescore()
                            +", time elapsed  =" +(System.currentTimeMillis() - startTime));


                //push the exact match mapping with current code into exact match stack. '15,6,2 Jeremy
                if (exactMatchMapping.getBasescore() > 0) {
                    if (k == 0 && exactMatchMapping.getWord().length() > 1) { //clear all previous traces if exact match phrase found
                        suggestLoLSnapshot = new LinkedList<>();
                        for (List<Pair<Mapping, String>> lpm : suggestionLoL) {
                            suggestLoLSnapshot.add(new LinkedList<>(lpm));
                            lpm.clear();
                        }
                        suggestionLoL.clear();
                        initialSize = 0;

                    }

                    if (newScore > highestScore) {
                        highestScore = newScore;
                        highestScoreIndex = k + initialSize;
                    }
                    List<Pair<Mapping, String>> suggestionList = new LinkedList<>();

                    //trace back to mappings in snapshot if the exact matching word is start with it.
                    if (suggestLoLSnapshot != null) {
                        for (int i = 0; i < suggestLoLSnapshot.size(); i++) {
                            if (suggestLoLSnapshot.get(i) != null && !suggestLoLSnapshot.get(i).isEmpty()
                                    && exactMatchMapping.getWord().startsWith(suggestLoLSnapshot.get(i).get(0).first.getWord())) {
                                suggestionList.add(suggestLoLSnapshot.get(i).get(0));
                                if (suggestLoLSnapshot.get(i).size() > 1) {
                                    for (int j = 1; j < suggestLoLSnapshot.get(i).size(); j++) {
                                        if (exactMatchMapping.getWord().startsWith(suggestLoLSnapshot.get(i).get(j).first.getWord()))
                                            suggestionList.add(suggestLoLSnapshot.get(i).get(j));
                                    }
                                }
                            }
                        }
                    }

                    suggestionList.add(new Pair<>(exactMatchMapping, code));
                    suggestionLoL.add(suggestionList);
                }
                k++;
                if (DEBUG || dumpRunTimeSuggestion)
                    Log.i(TAG, "makeRunTimeSuggestion(): Check  "+ k +"th exact match records. Time elapsed  = " + (System.currentTimeMillis() - startTime) );

            }while (completeCodeResultList.size() > k && completeCodeResultList.get(k).isExactMatchToCodeRecord() && k < 5); //process at most 5 exact match items.


            // clear suggestLoLSnapshot if it's not empty
            if (suggestLoLSnapshot != null) {
                for (List<Pair<Mapping, String>> lpm : suggestLoLSnapshot) {
                    lpm.clear();
                }
                suggestLoLSnapshot.clear();
            }
            if (!suggestionLoL.isEmpty() && highestScoreIndex != suggestionLoL.size() - 1) {//move bestSuggestionList to the last element
                List<Pair<Mapping, String>> bestSuggestionList = suggestionLoL.remove(highestScoreIndex);
                suggestionLoL.add(bestSuggestionList);

            }
            int place = chainOrder.isEmpty() ? 0 : Collections.max(chainOrder.values()) + 1;
            for (List<Pair<Mapping, String>> chain : suggestionLoL.subList(initialSize, suggestionLoL.size())) {
                chainOrder.put(chainStart(chain), place++);
            }

        } else {
            assert suggestionLoL != null;
            if (!suggestionLoL.isEmpty()) {  // no exact match recoreds found. search remaining code

                if (DEBUG || dumpRunTimeSuggestion)
                    Log.i(TAG, "makeRunTimeSuggestion() no exact match on complete code = " + code + ", time elapsed = " + (System.currentTimeMillis() - startTime));

                // The best chain is the last one. It stays there if nothing matches.
                // A tie is for the last one in the order of the table, whatever the keys before have found.
                // Otherwise the order depends on how many searches fast typing skipped.
                int highestScore = 0, i = 0, highestScoreIndex = -1;
                // What the related table knows of a phrase: 2 all of it, 1 only its tail, 0 nothing.
                int bestKnown = 0;
                int[] highestRelatedScores = new int[3];
                //iterate all previous exact match mapping and check for exact match on remaining code.
                List<List<Pair<Mapping, String>>> suggestionLoLBefore = new LinkedList<>(suggestionLoL);
                List<List<Pair<Mapping, String>>> suggestionLoLSnapShot = inTableOrder(suggestionLoL);
                suggestionLoL.clear();
                suggestionLoL.addAll(suggestionLoLSnapShot);
                for (List<Pair<Mapping, String>> suggestionList : suggestionLoLSnapShot) {
                    List<Pair<Mapping, String>> seedSuggestionList = suggestionLoL.remove(0);
                    if (highestScoreIndex > 0) highestScoreIndex--;
                    int lolSize = suggestionLoL.size();
                    boolean tieWins = true;

                    for (Pair<Mapping, String> p : suggestionList) {
                        String pCode = p.second;
                        if (pCode.length() < code.length() && code.startsWith(pCode)) {
                            String remainingCode = code.substring(pCode.length());
                            // A first tone here belongs to the word before, so only the chain that has it goes on.
                            if (remainingCode.startsWith(" ") && dbadapter.searchKeys(pCode + " ").endsWith(" ")) continue;
                            // A space is not one of the keys of a syllable.
                            remainingCode = remainingCode.replaceAll("^ +", "");
                            int remainingLength = remainingCode.trim().length();
                            if (remainingLength == 0 || remainingLength > maxCodeLength) continue;
                            if (DEBUG || dumpRunTimeSuggestion)
                                Log.i(TAG, "makeRunTimeSuggestion() working on previous exact match item = " + p.first.getWord() +
                                        " with base score = " + p.first.getBasescore() + ", average score = " + p.first.getBasescore() / p.first.getWord().length() +
                                        ", remainingCode =" + remainingCode + " , highestScoreIndex = " + highestScoreIndex + ", time elapsed =" + (System.currentTimeMillis() - startTime));


                            List<Mapping> resultList =  //do remaining code query
                                    getMappingByCodeFromCacheOrDB(remainingCode, false);
                            if (resultList == null) continue;

                            if (DEBUG || dumpRunTimeSuggestion)
                                Log.i(TAG, "makeRunTimeSuggestion() finish query on previous exact match item = " + p.first.getWord() +
                                        " , time elapsed =" + (System.currentTimeMillis() - startTime));

                            if (!resultList.isEmpty()
                                    && resultList.get(0).isExactMatchToCodeRecord()) {  //remaining code search got exact match
                                Mapping previousMapping = p.first;
                                if (resultList.get(0).getBasescore() < 2) continue;
                                BuiltPhrase built = buildPhrase(previousMapping.getWord(), resultList);
                                Mapping remainingCodeExactMatchMapping = built.last;
                                String phrase = built.word;
                                int phraseLen = codePointLength(phrase);
                                if (phraseLen < 2) continue;
                                int remainingScore = remainingCodeExactMatchMapping.getBasescore();
                                int codeLenBonus = remainingCodeExactMatchMapping.getCode().length() /
                                        remainingCodeExactMatchMapping.getWord().length() * CODE_LENGTH_BONUS_MULTIPLIER;
                                if (remainingScore > MIN_SCORE_THRESHOLD) remainingScore = MIN_SCORE_THRESHOLD;
                                remainingScore = remainingScore / remainingCodeExactMatchMapping.getWord().length() + codeLenBonus;

                                int previousScore = previousMapping.getBasescore() / previousMapping.getWord().length();
                                int averageScore = (previousScore + remainingScore) / 2;

                                if (DEBUG || dumpRunTimeSuggestion)
                                    Log.i(TAG, "makeRunTimeSuggestion() remaining code = " + remainingCode +
                                            ", got exact match  = " + remainingCodeExactMatchMapping.getWord() + " with base score = "
                                            + remainingScore + " average score =" + averageScore + " , highestScoreIndex = " + highestScoreIndex + ", time elapsed =" + (System.currentTimeMillis() - startTime));

                                Mapping relatedMapping = built.related;
                                int known = built.known;
                                // A phrase that the table knows comes before one with a known tail: 公開賽, not 工開賽.
                                if (known == 1 && bestKnown == 2) continue;
                                if (relatedMapping != null
                                        && (known == 2 && bestKnown == 1
                                        || relatedMapping.getBasescore() >= highestRelatedScores[known]
                                        && isBetter(averageScore + SCORE_ADJUSTMENT_INCREMENT, highestScore, tieWins))) {
                                    Mapping suggestMapping = new Mapping();
                                    suggestMapping.setRuntimeBuiltPhraseRecord();
                                    suggestMapping.setCode(phraseCode);
                                    suggestMapping.setWord(phrase);
                                    suggestMapping.setKnownPhrase(known > 0);
                                    bestKnown = known;
                                    highestRelatedScores[known] = relatedMapping.getBasescore();
                                    suggestMapping.setScore(relatedMapping.getBasescore());
                                    highestScore = (averageScore + SCORE_ADJUSTMENT_INCREMENT);
                                    suggestMapping.setBasescore(highestScore * phraseLen);
                                    List<Pair<Mapping, String>> newSuggestionList = new LinkedList<>(seedSuggestionList);
                                    newSuggestionList.add(new Pair<>(suggestMapping, code));
                                    suggestionLoL.add(newSuggestionList);
                                    highestScoreIndex = suggestionLoL.size() - 1;
                                    tieWins = false;
                                    if (DEBUG || dumpRunTimeSuggestion)
                                        Log.i(TAG, "makeRunTimeSuggestion()  run-time suggest phrase verified from related table ="
                                                + phrase + ", basescore from related table = " + relatedMapping.getBasescore() + " " +
                                                ", new average score = " + highestScore + " , highestScoreIndex = " + highestScoreIndex+ ", time elapsed =" + (System.currentTimeMillis() - startTime));
                                } else if (isBetter(averageScore, highestScore, tieWins)) {
                                    bestKnown = known;
                                    Mapping suggestMapping = new Mapping();
                                    suggestMapping.setRuntimeBuiltPhraseRecord();
                                    suggestMapping.setCode(phraseCode);
                                    suggestMapping.setWord(phrase);
                                    suggestMapping.setKnownPhrase(known > 0);
                                    highestScore = averageScore;
                                    suggestMapping.setBasescore(highestScore * phraseLen);

                                    List<Pair<Mapping, String>> newSuggestionList = new LinkedList<>(seedSuggestionList);
                                    newSuggestionList.add(new Pair<>(suggestMapping, code));
                                    suggestionLoL.add(newSuggestionList);
                                    highestScoreIndex = suggestionLoL.size() - 1;
                                    tieWins = false;

                                    if (DEBUG || dumpRunTimeSuggestion)
                                        Log.i(TAG, "makeRunTimeSuggestion()  run-time suggest phrase =" + phrase
                                                + ", new average score = " + highestScore + " , highestScoreIndex = " + highestScoreIndex+ ", time elapsed =" + (System.currentTimeMillis() - startTime));
                                }
                            }
                        }
                    }
                    if (lolSize == suggestionLoL.size()) {
                        suggestionLoL.add(seedSuggestionList);
                        if (DEBUG || dumpRunTimeSuggestion)
                            Log.i(TAG, "makeRunTimeSuggestion()  no new suggestion list. add back the seed suggestion list to location 0 because of last run.");
                    }
                    i++;
                    if (DEBUG || dumpRunTimeSuggestion)
                        Log.i(TAG, "makeRunTimeSuggestion() : remaing cod search +" + i +"th run.  time elapsed = " + (System.currentTimeMillis()-startTime));
                }
                if (highestScoreIndex < 0) {
                    suggestionLoL.clear();
                    suggestionLoL.addAll(suggestionLoLBefore);
                } else if (highestScoreIndex != suggestionLoL.size() - 1) {//move bestSuggestionList to the last element
                    List<Pair<Mapping, String>> bestSuggestionList = suggestionLoL.remove(highestScoreIndex);
                    suggestionLoL.add(bestSuggestionList);
                }

            }
        }

        //push best suggestion to stack
        List<Pair<Mapping, String>> bestSuggestionList;
        if (!suggestionLoL.isEmpty()) {
            bestSuggestionList = suggestionLoL.get(suggestionLoL.size() - 1);
            if (bestSuggestionList != null && !bestSuggestionList.isEmpty()) {
                bestSuggestionStack.push(bestSuggestionList.get(bestSuggestionList.size() - 1));
            }
        }
        /*
        //find confirmed best suggestion with longest common string
        if (bestSuggestionStack != null && !bestSuggestionStack.isEmpty() && bestSuggestionStack.size() > 1) {
            for (int i = bestSuggestionStack.size() - 1; i > 0; i--) {
                if (code.length() - bestSuggestionStack.get(i).first.getCode().length() > maxCodeLength) {
                    String lastBestSuggestion = bestSuggestionStack.get(i - 1).first.getWord(), bestSuggestion = bestSuggestionStack.get(i).first.getWord();
                    if (lastBestSuggestion != null &&
                            lastBestSuggestion.length() > 1 && bestSuggestion.length() >= lastBestSuggestion.length()) {
                        String tempBestSuggestion = lcs(lastBestSuggestion, bestSuggestion);
                        if (confirmedBestSuggestion == null) {
                            confirmedBestSuggestion = tempBestSuggestion;
                        } else if (lastConfirmedBestSuggestion == null
                                || tempBestSuggestion.length() > lastConfirmedBestSuggestion.length()) {
                            lastConfirmedBestSuggestion = confirmedBestSuggestion;
                            confirmedBestSuggestion = tempBestSuggestion;
                        }
                    }
                    break;
                }
            }
            if ((DEBUG || dumpRunTimeSuggestion)) {
                if (lastConfirmedBestSuggestion != null)
                    Log.i(TAG, "makeRunTimeSuggestion() last confirmed best suggestion = " + lastConfirmedBestSuggestion);
                if (confirmedBestSuggestion != null)
                    Log.i(TAG, "makeRunTimeSuggestion() confirmed best suggestion = " + confirmedBestSuggestion);
                if (!bestSuggestionStack.isEmpty()) {
                    int i = 0;
                    for (Pair<Mapping, String> it : bestSuggestionStack) {
                        Log.i(TAG, "makeRunTimeSuggestion() best suggestion stack (" + (i) + ")= " + bestSuggestionStack.get(i).first.getWord());
                        i++;
                    }
                }
            }
        }
        */

        // dump suggestion list of list
        //if ((DEBUG || dumpRunTimeSuggestion) &&
            //    suggestionLoL != null && !suggestionLoL.isEmpty()) {
            //for (int i = 0; i < suggestionLoL.size(); i++) {
                //if (suggestionLoL.get(i) != null && !suggestionLoL.get(i).isEmpty()) {
                    //for (int j = 0; j < suggestionLoL.get(i).size(); j++) {
                        //Log.i(TAG, "makeRunTimeSuggestion() suggestionLoL(" + i + ")(" + j + "): word="
                        //        + suggestionLoL.get(i).get(j).first.getWord() + ", code=" + suggestionLoL.get(i).get(j).second
                        //        + ", base score=" + suggestionLoL.get(i).get(j).first.getBasescore()
                        //        + ", average base score=" + suggestionLoL.get(i).get(j).first.getBasescore() / suggestionLoL.get(i).get(j).first.getWord().length()
                        //        + ", score=" + suggestionLoL.get(i).get(j).first.getScore());
                    //}
                //}
           // }

            //Log.i(TAG,"makeRunTimeSuggestion() time elapsed = " +  (System.currentTimeMillis()- startTime ) );
        //}
    }

    /*
    *   return longest common substring with recursive method.
     */
    /**
     * Computes the Longest Common Substring (LCS) of two strings.
     *
     * @param a First string.
     * @param b Second string.
     * @return The longest common substring.
     */
    protected String lcs(String a, String b) {
        int aLen = a.length();
        int bLen = b.length();
        if (aLen == 0 || bLen == 0) {
            return "";
        } else if (a.charAt(aLen - 1) == b.charAt(bLen - 1)) {
            return lcs(a.substring(0, aLen - 1), b.substring(0, bLen - 1))
                    + a.charAt(aLen - 1);
        } else {
            String x = lcs(a, b.substring(0, bLen - 1));
            String y = lcs(a.substring(0, aLen - 1), b);
            return (x.length() > y.length()) ? x : y;
        }
    }

    /*
    * Jeremy '15,7,12 synchronized the method called from LIMEService only
    */
    /**
     * Retrieves a list of candidate mappings for a given input code.
     * <p>
     * This is an overload for {@link #getMappingByCode(String, boolean, boolean, boolean)}.
     *
     * @param code          The input code to search for.
     * @param softkeyboard  True if input is from software keyboard, false for hardware.
     * @param getAllRecords True to retrieve all matching records, false for a limited set.
     * @return A list of matching {@link Mapping} objects.
     * @throws RemoteException If a database error occurs.
     */
    public synchronized List<Mapping> getMappingByCode(String code, boolean softkeyboard, boolean getAllRecords) throws RemoteException {
        return getMappingByCode(code, softkeyboard, getAllRecords, false);
    }

    private static boolean  abandonPhraseSuggestion = false;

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
        if (emojiCategoryPagesCache != null) {
            return copyEmojiCategoryPages(emojiCategoryPagesCache);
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

    public void recordEmojiUsage(String value) {
        dbadapter.recordEmojiUsage(value, System.currentTimeMillis() / 1000L);
        if (emojicache != null) {
            emojicache.clear();
        }
        emojiCategoryPagesCache = null;
    }

    /**
     * Learn a picked English suggestion by incrementing its score in the scored dictionary.
     * Delegates to LimeDB (UPDATE-only, +1). See docs/ENG_AUTO_COMPLETION.md "Learning".
     */
    public void recordEnglishUsage(String word) {
        if (dbadapter != null) {
            dbadapter.recordEnglishUsage(word);
        }
    }

    /**
     * Core method to retrieve mappings for a code from cache or database.
     * <p>
     * Handles complex logic including:
     * <ul>
     *     <li>Cache lookup and management.</li>
     *     <li>Runtime phrase suggestion generation.</li>
     *     <li>English word suggestion fallback.</li>
     *     <li>Result sorting and filtering.</li>
     * </ul>
     *
     * @param code           The input code.
     * @param softkeyboard   True if soft keyboard.
     * @param getAllRecords  True to fetch all records.
     * @param prefetchCache  True if this request is a background prefetch.
     * @return List of mappings.
     * @throws RemoteException If database fails.
     */
    public List<Mapping> getMappingByCode(String code, boolean softkeyboard, boolean getAllRecords, boolean prefetchCache)
            throws RemoteException {
        if (DEBUG||dumpRunTimeSuggestion)
            Log.i(TAG, "getMappingByCode(): code=" + code);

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

        //codeLengthMap.clear();//Jeremy '12,6,2 reset the codeLengthMap

        List<Mapping> result = new LinkedList<>();
        // clear mappingidx when user switching between softkeyboard and hard keyboard. Jeremy '11,6,11
        if (isPhysicalKeyboardPressed == softkeyboard)
            isPhysicalKeyboardPressed = !softkeyboard;

        // Jeremy '11,9, 3 remove cached keyname when request full records
        if (getAllRecords && keynamecache.get(cacheKey(code)) != null)
            keynamecache.remove(cacheKey(code));

        int size = code.length();

        //boolean hasMore = false;


        // 12,6,4 Jeremy. Ascending a ab abc... looking up db if the cache is not exist
        //'15,6,4 Jeremy. Do exact search only in between search mode (1 time only).
        List<Mapping> resultList
                = getMappingByCodeFromCacheOrDB(code, getAllRecords);


        //Jeremy '15,7,16 reset abandonPhraseSuggestion if code length ==1
        // Skip for prefetch queries — they are background cache warming, not real user input,
        // and must not disturb the phrase suggestion state.
        if (!prefetchCache && mLIMEPref.getSmartChineseInput() && abandonPhraseSuggestion && code.length()==1){
            clearRunTimeSuggestion(false);
        }
        // A prefetch runs beside a change of the database, and it does not need the keys.
        String keys = prefetchCache ? code : dbadapter.searchKeys(code);
        // make run-time suggestion '15, 6, 9 Jeremy.
        if (!abandonPhraseSuggestion && !prefetchCache && mLIMEPref.getSmartChineseInput()) {
            makeRunTimeSuggestion(code, keys, resultList);
        }

        // 12,6,4 Jeremy. Descending  abc ab a... Build the result candidate list.
        //'15,6,4 Jeremy. Do exact search only in between search mode.
        //for (int i = 0; i < ((LimeDB.getBetweenSearch()) ? 1 : size); i++) {
        String cacheKey = cacheKey(code);
        List<Mapping> cacheTemp = cache.get(cacheKey);
        if (cacheTemp == null) cacheTemp = resultList;


        if (cacheTemp != null) {
            List<Mapping> resultlist = cacheTemp;

            //if getAllRecords is true and result list or related list has has more mark in the end
            // recall LimeDB.GetMappingByCode with getAllRecords true.
            if (getAllRecords &&
                    resultlist.size() > 1 && resultlist.get(resultlist.size() - 1).isHasMoreRecordsMarkRecord()) {
                try {
                    int generation = cacheGeneration();
                    cacheKey = cacheKey(code);
                    List<Mapping> all = dbadapter.getMappingByCode(code, !isPhysicalKeyboardPressed, true);
                    if (all != null) { // After an error the short list stays.
                        cacheTemp = all;
                        cacheIfCurrent(cacheKey, all, generation);
                    }
                } catch (Exception e) {
                    Log.e(TAG, "Error in search operation", e);
                }

            }
        }

        if (cacheTemp != null) {
            List<Mapping> resultlist = cacheTemp;
            //List<Mapping> relatedtlist = cacheTemp.second;

            if (DEBUG || dumpRunTimeSuggestion)
                Log.i(TAG, "getMappingByCode() code=" + code + " resultlist.size()=" + resultlist.size() + ", abandonPhraseSuggestion:" + abandonPhraseSuggestion);


            boolean hasRows = !resultlist.isEmpty();
            //if (i == 0) {
            if (resultlist.isEmpty() && code.length() > 1) {
                //If the result list is empty we need to go back to last result list with nonzero result list
                String wayBackCode = code;
                do {
                    wayBackCode = wayBackCode.substring(0, wayBackCode.length() - 1);
                    cacheTemp = cache.get(cacheKey(wayBackCode));
                    if (cacheTemp != null)
                        resultlist = cacheTemp;
                } while (resultlist.isEmpty() && wayBackCode.length() > 1);
            }


            Mapping self = new Mapping();
            self.setWord(code);
            self.setCode(code);
            self.setComposingCodeRecord();
            // put run-time built suggestion if it's present
                    /*List<Pair<Mapping, String>> bestSuggestionList = null;
                    Mapping bestSuggestion = null;
                    if (!suggestionLoL.isEmpty()) {
                        bestSuggestionList = suggestionLoL.get(suggestionLoL.size() - 1);
                    }
                    if (bestSuggestionList != null && !bestSuggestionList.isEmpty()) {
                        bestSuggestion = bestSuggestionList.get(bestSuggestionList.size() - 1).first;
                    }*/

            //Jeremy '15,7,16 check english suggestion if code length > maxCodeLength
            Mapping englishSuggestion = null;
            boolean english = false;
            boolean phonetic = tablename.equals(LIME.DB_TABLE_PHONETIC);
            // In 注音 a last space can stay, because it can be a tone. It is no part of an English word.
            String letters = keys.trim();
            if (letters.length() > maxCodeLength) {
                List<Mapping> englishSuggestions = getEnglishSuggestions(letters);
                if(englishSuggestions!=null && !englishSuggestions.isEmpty()) {
                    englishSuggestion = englishSuggestions.get(0);
                    englishSuggestion.setRuntimeBuiltPhraseRecord();
                    englishSuggestion.setCode(code);
                }
                english = englishSuggestion != null || !prefetchCache && isEnglishWord(phonetic ? letters : withoutEndMark(letters));
            }


            Pair<Mapping, String> bestPair = bestPair();
            Mapping bestSuggestion = bestPair == null ? null : bestPair.first;
            int averageScore = 0;
            int bestSuggestionLength = 0;
            if (bestSuggestion != null) {
                String bestSuggestionWord = bestSuggestion.getWord();
                bestSuggestionLength = (bestSuggestionWord == null) ? 0 : bestSuggestionWord.length();
                if (bestSuggestionLength > 0) {
                    averageScore = bestSuggestion.getBasescore() / bestSuggestionLength;
                }
            }
            if (bestSuggestion != null    // the last element is run-time built suggestion from remaining code query
                    && (abandonPhraseSuggestion
                    || bestSuggestion.isExactMatchToCodeRecord() //will be the first item of result list, dont' add duplicated item
                    || mappingListContainsWord(resultlist, bestSuggestion.getWord())
                    || bestSuggestionLength <= 1
                    || averageScore <= (englishSuggestion == null ? MIN_SCORE_THRESHOLD : MAX_SCORE_THRESHOLD))) {
                bestSuggestion = null;
            }
            boolean takesEveryKey = false;
            if (bestSuggestion != null) {
                String phraseCode = bestSuggestion.getCode();
                takesEveryKey = keys.equals(bestPair.second)
                        || phraseCode != null && code.toLowerCase(Locale.US).startsWith(phraseCode)
                        && code.substring(phraseCode.length()).trim().isEmpty();
                if (takesEveryKey) {
                    // The listed phrase takes every typed space and tone, so it is highlighted and the next space picks it.
                    bestSuggestion = new Mapping(bestSuggestion);
                    bestSuggestion.setCode(code);
                }
            } else if (!prefetchCache && englishSuggestion != null && averageScore <= MAX_SCORE_THRESHOLD) {
                // Prefetch queries are background cache warming, not real user input:
                // they must not clear the runtime phrase suggestion state (mirrors the
                // !prefetchCache guards above at the reset / makeRunTimeSuggestion paths).
                clearRunTimeSuggestion(true);
            } else {
                englishSuggestion = null;
            }

            // The guess of issue 235: what Space, Enter, a symbol key and the end key write.
            // The typed keys are the first record for mixed input. They carry the mark if they are the choice.
            // Three common characters with short codes have an average of exactly 200.
            boolean strongPhrase = averageScore >= MAX_SCORE_THRESHOLD;
            boolean strongerThanEnglish = averageScore > MAX_SCORE_THRESHOLD;
            // Every syllable of 注音 is a word, so a phrase of 連打 needs no other proof.
            boolean goodPhrase = bestSuggestion != null
                    && (strongPhrase || phonetic || bestSuggestion.isKnownPhrase());
            Mapping row = resultlist.isEmpty() ? null : resultlist.get(0);
            boolean chooseRow;
            if (hasRows && (row.isExactMatchToCodeRecord() || code.equalsIgnoreCase(row.getCode()))) {
                chooseRow = true;
            } else if (row == null || prefetchCache
                    || english && !(takesEveryKey && strongerThanEnglish)
                    || takesEveryKey && goodPhrase) {
                chooseRow = false;
            } else if (phonetic) {
                chooseRow = bestSuggestion == null; // The first syllable stays on offer.
            } else if (hasRows && codeLength(row) >= keys.length()) {
                chooseRow = true; // The user has only begun this code.
            } else {
                chooseRow = bestSuggestion == null && codeLength(row) < keys.length()
                        && beginsCode(withoutEndMark(keys.substring(codeLength(row))));
            }
            boolean choosePhrase = !chooseRow && takesEveryKey && goodPhrase && (!english || strongerThanEnglish);

            result.add(self);
            result.addAll(resultlist);
            Mapping suggestion = bestSuggestion != null ? bestSuggestion : englishSuggestion;
            if (suggestion != null) {
                int end = result.size();
                if (result.get(end - 1).isHasMoreRecordsMarkRecord()) end--;
                // A weak phrase comes behind the rows of the table.
                result.add(bestSuggestion != null && !goodPhrase ? end : chooseRow ? 2 : 1, suggestion);
            }
            self.setDefaultChoice(!chooseRow && !choosePhrase && result.size() > 1);

            if (!resultlist.isEmpty()) {
                /*
                int rsize = result.size();
                if (result.get(rsize - 1).isHasMoreRecordsMarkRecord()) {
                    //do not need to touch the has more record in between search mode. Jeremy '15,6,4
                    result.remove(rsize - 1);
                    hasMore = true;

                    }
                    */
                if (DEBUG)
                    Log.i(TAG, "getMappingByCode() code=" + code + "  result list added resultlist.size()="
                            + resultlist.size());

            }

        }
        //codeLengthMap is deprecated and replace by exact match stack scheme '15,6,3 jeremy
        //codeLengthMap.add(new Pair<>(code.length(), result.size()));  //Jeremy 12,6,2 preserve the code length in each loop.
        //if (DEBUG) 	Log.i(TAG, "getMappingByCode() codeLengthMap  code length = " + code.length() + ", result size = " + result.size());

        code = code.substring(0, code.length() - 1);
        if (DEBUG)
            Log.i(TAG, "getMappingByCode() code=" + code + " result.size()=" + result.size());

        return result;

    }

    /** Asks for the word itself. The English suggestions are only longer words. */
    private boolean isEnglishWord(String keys) {
        for (int i = 0; i < keys.length(); i++) {
            char key = keys.charAt(i);
            if (!(key >= 'a' && key <= 'z' || key >= 'A' && key <= 'Z')) return false;
        }
        return dbadapter.isEnglishWord(keys.toLowerCase(Locale.US));
    }

    /** These keys are a code, or a longer code begins with them. */
    private boolean beginsCode(String keys) {
        List<Mapping> rows = dbadapter.keepLastCode(() -> getMappingByCodeFromCacheOrDB(keys, false));
        return rows != null && !rows.isEmpty()
                && (rows.get(0).isExactMatchToCodeRecord() || codeLength(rows.get(0)) >= keys.length());
    }

    /** A comma or a full stop after the keys belongs to the sentence. A longer code with it begins with the other keys. */
    private static String withoutEndMark(String keys) {
        return keys.length() > 1 && (keys.endsWith(",") || keys.endsWith(".")) ? keys.substring(0, keys.length() - 1) : keys;
    }

    private static int codeLength(Mapping mapping) {
        return mapping.getCode() == null ? 0 : mapping.getCode().length();
    }

    private static boolean mappingListContainsWord(List<Mapping> mappings, String word) {
        if (mappings == null || word == null) return false;
        for (Mapping mapping : mappings) {
            if (mapping != null && word.equals(mapping.getWord())) {
                return true;
            }
        }
        return false;
    }




    /**
     * Retrieves the mapping list from cache, or queries the database if not found.
     * <p>
     * Separated from {@code getMappingByCode} to modularize cache/DB logic.
     *
     * @param queryCode     The code to look up.
     * @param getAllRecords Whether to retrieve all matching records.
     * @return List of mappings.
	 */
    private List<Mapping> getMappingByCodeFromCacheOrDB(String queryCode, Boolean getAllRecords) {
        LimeDB db = dbadapter;
        if (db == null) {
            return new LinkedList<>();
        }

        int generation = cacheGeneration();
        String cachedKey = cacheKey(queryCode);
        assert cachedKey != null;
        if (cachedKey.isEmpty()) {
            return new LinkedList<>();
        }
        List<Mapping> cacheTemp = cache.get(cachedKey);

        if (DEBUG)
            Log.i(TAG, " getMappingByCode() check if cached exist on code = '" + queryCode + "'");

        if (cacheTemp == null) {
            // 25/Jul/2011 by Art
            // Just ignore error when something wrong with the result set
            try {
                cacheTemp = db.getMappingByCode(queryCode, !isPhysicalKeyboardPressed, getAllRecords);
                if (cacheTemp != null) cacheIfCurrent(cachedKey, cacheTemp, generation);
                //Jeremy '12,6,5 check if need to update code remap cache
                if (cacheTemp != null
                        && !cacheTemp.isEmpty() && cacheTemp.get(0) != null
                        && cacheTemp.get(0).isExactMatchToCodeRecord()) {
                    String remappedCode = cacheTemp.get(0).getCode();
                    if (!queryCode.equals(remappedCode)) {
                        String key = cacheKey(remappedCode);
                        coderemapcache.compute(key, (ignored, previous) -> {
                            List<String> aliases = previous == null
                                    ? new ArrayList<>(Collections.singletonList(remappedCode))
                                    : new ArrayList<>(previous);
                            if (!aliases.contains(queryCode)) aliases.add(queryCode);
                            return aliases;
                        });
                    }

                }

            } catch (Exception e) {
                Log.e(TAG, "Error in search operation", e);
            }
        }
        return cacheTemp;


}

    /**
     * Determines the actual length of the code matched by a selected mapping.
     * <p>
     * Useful for separating the matched portion of the input from the remaining buffer.
     * Also triggers learning of runtime-built phrases.
     *
     * @param selectedMapping The user-selected mapping.
     * @param currentCode     The current input buffer.
     * @return The length of the code corresponding to the selection.
     */
    // synchronized: the snapshot and reset of runtime history runs on
    // the main thread at candidate pick and must not interleave with makeRunTimeSuggestion.
    protected synchronized int getRealCodeLength(final Mapping selectedMapping, String currentCode) {
        if (DEBUG)
            Log.i(TAG, "getRealCodeLength()");

        String code = selectedMapping.getCode();
        int realCodeLen = code == null || code.isEmpty() ? currentCode.length() : code.length();
        // EZ has one alias key, not two readings per key, so its codes keep their length.
        boolean dualMapped = LimeDB.isCodeDualMapped()
                && !(tablename.equals(LIME.IM_EZ) && !isPhysicalKeyboardPressed);
        if (dualMapped) { //abandon LD support for dual mapped codes. Jeremy '15,6,5
            realCodeLen = currentCode.length();
        } else {
            if (tablename.equals(LIME.DB_TABLE_PHONETIC)) {
                String selectedPhoneticKeyboardType = mLIMEPref.getPhoneticKeyboardType();
                String lcode = currentCode;
                if (selectedPhoneticKeyboardType.startsWith(LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN)) {
                    lcode = dbadapter.preProcessingRemappingCode(currentCode);
                }
                String last = dbadapter.lastTones(lcode);
                // A runtime phrase carries the typed keys, other rows carry standard keys.
                if (selectedMapping.isRuntimeBuiltPhraseRecord() && code != null && currentCode.startsWith(code)) {
                    code = dbadapter.lastTones(lcode.substring(0, code.length()));
                }
                realCodeLen = PhraseLearning.consumed(code, lcode, last);
            }
        }

        // learn ld phrase if the select mapping is run-time suggestion
        final List<List<Pair<Mapping, String>>> suggestionLoL = SearchServer.suggestionLoL;
        if (mLIMEPref != null && mLIMEPref.getLearnPhrase()
                && selectedMapping.isRuntimeBuiltPhraseRecord()
                && suggestionLoL != null && !suggestionLoL.isEmpty()) {

            List<Pair<Mapping, String>> entries = new ArrayList<>();
            HashSet<List<String>> seen = new HashSet<>();
            for (Pair<Mapping, String> pair : suggestionLoL.get(suggestionLoL.size() - 1)) {
                if (!selectedMapping.getWord().startsWith(pair.first.getWord())) continue;
                if (pair.first.getWord().length() > 8) break;
                String learned = pair.second;
                if (tablename.equals(LIME.DB_TABLE_PHONETIC)) {
                    learned = dbadapter.preProcessingRemappingCode(learned).trim(); // The table has no space for the first tone.
                    if (codePointLength(pair.first.getWord()) > 1) learned = PhraseLearning.withoutTones(learned);
                }
                if (!learned.isEmpty() && seen.add(Arrays.asList(learned, pair.first.getWord()))) {
                    entries.add(new Pair<>(pair.first, learned));
                }
            }
            final String table = tablename;
            new Thread(() -> {
                for (Pair<Mapping, String> entry : entries) {
                    dbadapter.waitForDatabaseToLearn();
                    dbadapter.addOrUpdateMappingRecord(table, entry.second, entry.first.getWord(), -1);
                    evictLearned(entry.second, table);
                }
            }).start();
        }

        // Every chain starts at the old front, even if shorter than the suffix.
        if (realCodeLen < currentCode.length() && suggestionLoL != null) clearRunTimeSuggestion(false);
        return realCodeLen;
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
        synchronized (CACHE_LOCK) {
            // A query that started before the reset must not store its old rows in the new cache.
            cacheGeneration++;
            cache = new ConcurrentHashMap<>(LIME.SEARCHSRV_RESET_CACHE_SIZE);
        }
        engcache = new ConcurrentHashMap<>(LIME.SEARCHSRV_RESET_CACHE_SIZE);
        emojicache = new ConcurrentHashMap<>(LIME.SEARCHSRV_RESET_CACHE_SIZE);
        relatedcache = new ConcurrentHashMap<>(LIME.SEARCHSRV_RESET_CACHE_SIZE);
        emojiCategoryPagesCache = null;
        keynamecache = new ConcurrentHashMap<>(LIME.SEARCHSRV_RESET_CACHE_SIZE);
        coderemapcache = new ConcurrentHashMap<>(LIME.SEARCHSRV_RESET_CACHE_SIZE);

        //  initial exact match stack here
        suggestionLoL = new LinkedList<>();
        bestSuggestionStack = new Stack<>();

    }


    /**
     * Updates the score of a cached mapping and evicts then re-warms affected
     * cache entries from the database.
     * <p>
     * Mirrors the iOS evict-and-re-warm pattern: instead of mutating the in-memory
     * {@code ArrayList} on a background thread (which caused a race and produced an
     * approximated sort order), this evicts the exact-match entry and its prefixes,
     * then re-queries the DB so the rewarmed cache reflects the true {@code ORDER BY}.
     *
     * @param cachedMapping The mapping with the updated score.
     */
    private void updateScoreCache(Mapping cachedMapping) {
        updateScoreCache(cachedMapping, tablename);
    }

    /** The score belongs to every row of the word, and any typed spelling can show one of them. */
    private void evictPicked(Mapping picked, String table) {
        List<String> codes = new ArrayList<>();
        codes.add(picked.getCode().toLowerCase(Locale.US));
        List<Mapping> rows = dbadapter.getMappingByWord(picked.getWord(), table);
        if (rows != null) {
            for (Mapping row : rows) if (row != null && row.getCode() != null) codes.add(row.getCode().toLowerCase(Locale.US));
        }
        evictLearned(codes, table);
    }

    private void updateScoreCache(Mapping cachedMapping, String table) {
        if (DEBUG) Log.i(TAG, "updateScoreCache(): code=" + cachedMapping.getCode());

        // Learning scores a runtime phrase itself. Its candidate has no row, so its score means nothing here.
        if (cachedMapping.isRuntimeBuiltPhraseRecord()) return;
        dbadapter.waitForDatabaseToLearn();
        dbadapter.addScore(cachedMapping, table);
        if (!table.equals(tablename)) {
            if (!cachedMapping.isRelatedPhraseRecord()) evictPicked(cachedMapping, table);
            return;
        }
        // Jeremy '11,7,29 update cached here
        if (!cachedMapping.isRelatedPhraseRecord()) {
            String code = cachedMapping.getCode().toLowerCase(Locale.US);
            String cachekey = cacheKey(code);

            // Always evict the full-code cache entry (harmless if not cached) and the
            // remapped-code mappings for this code. DB score just changed, so any
            // in-memory copy under this key is stale.
            if (cache.remove(cachekey) == null) {
                removeRemappedCodeCachedMappings(code);
            }

            // Always evict every prefix cache entry and re-warm each from the DB.
            // This is required even when the full-code cache has no entry — which
            // is the common partial-match case: user typed "g", picked 也
            // (code="gds"). The stale score lives in cache["g"], not cache["gds"].
            // Without this, the next lookup of "g" returns the stale Mapping and
            // addScore() writes back the same stale score + 1, so the DB appears
            // "stuck" at the first bump. Issue #49 follow-up.
            List<String> evictedPrefixes = updateSimilarCodeCache(code);
            evictPicked(cachedMapping, table);
            try {
                getMappingByCode(code, !isPhysicalKeyboardPressed, false, true);
                for (String prefix : evictedPrefixes) {
                    getMappingByCode(prefix, !isPhysicalKeyboardPressed, false, true);
                }
            } catch (RemoteException e) {
                Log.e(TAG, "updateScoreCache(): re-warm failed", e);
            }
        }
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
        new Thread(() -> {
            phrases.addAll(learnRelatedPhrase(scores));
            learnLDPhrase(phrases, table);
        }).start();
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
        if (!phrases.isEmpty()) new Thread(() -> learnLDPhrase(phrases, table)).start();
    }

    /**
     * Learns associations between consecutive words in a sentence (related phrases).
     *
     * @param localScorelist The list of mappings selected during the session.
     */
    private List<List<Mapping>> learnRelatedPhrase(List<Mapping> localScorelist) {
        List<List<Mapping>> pairs = new ArrayList<>();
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
                                PhraseLearning.validSecond(unit2)

                                //allow unit2 to be chinese punctuation symbols.
                                //&& !unit.getCode().equals(unit.getWord())//Jeremy '12,6,13 avoid learning mixed mode english
                                //&& !unit2.getCode().equals(unit2.getWord())
                                ///&& unit2.getId() !=null
                                ) {

                            int score;

                            //if (unit.getId() != null && unit2.getId() != null) //Jeremy '12,7,2 eliminate learning english words.
                            dbadapter.waitForDatabaseToLearn();
                            score = dbadapter.addOrUpdateRelatedPhraseRecord(unit.getWord(), unit2.getWord());
                            // Invalidate related cache (both stage keys) — mirrors iOS.
                            if (relatedcache != null) {
                                relatedcache.remove("I|" + unit.getWord());
                                relatedcache.remove("F|" + unit.getWord());
                            }
                            if (DEBUG)
                                Log.i(TAG, "learnRelatedPhrase(), the return score = " + score);
                            //Jeremy '12,6,7 learn LD phrase if the score of userdic is > 20
                            if (score > 20 && mLIMEPref.getLearnPhrase()) {
                                pairs.add(Arrays.asList(unit, unit2));
                            }
                        }
                    }
                }
            }
        }
        return pairs;
    }

    private void learnLDPhrase(ArrayList<List<Mapping>> phrases) {
        learnLDPhrase(phrases, tablename);
    }

    private void learnLDPhrase(ArrayList<List<Mapping>> phrases, String table) {
        if (phrases == null) return;
        for (List<Mapping> phrase : phrases) {
            PhraseLearning.learn(phrase, LIME.DB_TABLE_PHONETIC.equals(table),
                    word -> {
                        dbadapter.waitForDatabaseToLearn();
                        return dbadapter.getMappingByWord(word, table);
                    },
                    (code, word) -> {
                        dbadapter.waitForDatabaseToLearn();
                        dbadapter.addOrUpdateMappingRecord(table, code, word, -1);
                        evictLearned(code, table);
                    });
        }
    }

    /**
     * Removes cached mappings for codes that have been remapped.
     *
     * @param code The original code.
     */
    private void removeRemappedCodeCachedMappings(String code) {
        removeRemappedCodeCachedMappings(code, tablename);
    }

    private void removeRemappedCodeCachedMappings(String code, String table) {
        if (DEBUG)
            Log.i(TAG, "removeRemappedCodeCachedMappings() on code ='" + code + "' coderemapcache.size=" + coderemapcache.size());
        List<String> codelist = coderemapcache.get(cacheKey(code, table));
        if (codelist != null) {
            for (String entry : codelist) {
                if (DEBUG)
                    Log.i(TAG, "removeRemappedCodeCachedMappings() remove code= '" + entry + "' from cache.");
                cache.remove(cacheKey(entry, table));
            }
        } else
            cache.remove(cacheKey(code, table)); //Jeremy '12,6,6 no remap. remove the code mapping from cache.
    }

    /**
     * Updates the cache for codes similar to the modified code (e.g., prefix matches).
     *
     * @param code The modified code.
     * @return The list of prefix codes that were actually evicted from the cache so
     *         callers can re-warm them from the DB on the current thread.
     */
    private List<String> updateSimilarCodeCache(String code) {
        return updateSimilarCodeCache(code, tablename);
    }

    private List<String> updateSimilarCodeCache(String code, String table) {
        if (DEBUG)
            Log.i(TAG, "updateSimilarCodeCache(): code = '" + code + "'");
        List<String> evictedPrefixes = new LinkedList<>();
        String cachekey;
        List<Mapping> cachedList;// = cache.get(cachekey);
        int len = code.length();
        if (len > 5) len = 5; //Jeremy '12,6,7 change max backward level to 5.
        for (int k = 1; k < len; k++) {
            String key = code.substring(0, code.length() - k);
            cachekey = cacheKey(key, table);
            cachedList = cache.get(cachekey);
            if (DEBUG)
                Log.i(TAG, "updateSimilarCodeCache(): cachekey = '" + cachekey + "' cachedList == null :" + (cachedList == null));
            if (cachedList != null) {
                cache.remove(cachekey);
                evictedPrefixes.add(key);
            } else {
                if (DEBUG)
                    Log.i(TAG, "updateSimilarCodeCache(): code not in cache. update to db only on code = '" + key + "'");
                removeRemappedCodeCachedMappings(key, table);
            }
        }
        // Prefetch if code length == 1 (moved outside loop since loop doesn't execute when code.length() == 1)
        if (code.length() == 1) {
            try {
                getMappingByCode(code, !isPhysicalKeyboardPressed, false, true);
            } catch (RemoteException e) {
                Log.e(TAG, "Error in search operation", e);
            }
        }
        return evictedPrefixes;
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
            keynamecache.put(cacheKey, result);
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
        if (updateMapping != null) {
            final Mapping updateMappingTemp = new Mapping(updateMapping);
            synchronized (scorelist) {
                scorelist.add(updateMappingTemp);
            }
            final String table = tablename;
            Thread UpdatingThread = new Thread() {
                public void run() {
                    updateScoreCache(updateMappingTemp, table);
                }
            };
            UpdatingThread.start();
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
        if (mLIMEPref != null && !mLIMEPref.getLearnPhrase()) {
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
        if (cache != null) {
            cache.clear();
        }
        if (engcache != null) {
            engcache.clear();
        }
        if (emojicache != null) {
            emojicache.clear();
        }
        if (keynamecache != null) {
            keynamecache.clear();
        }

        if (coderemapcache != null) {
            coderemapcache.clear();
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
        if(DEBUG||dumpRunTimeSuggestion){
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

        if(DEBUG||dumpRunTimeSuggestion){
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

/*
    private class runTimeSuggestion {

        private List<List<Pair<Mapping, String>>> suggestionLoL;
        private int level;

        public runTimeSuggestion() {
            suggestionLoL = new LinkedList<>();
        }

        public void addExactMatch(String code, List<Mapping> completeCodeResultList) {
            Mapping exactMatchMapping;
            level++;

            int i = 0;
            do {
                exactMatchMapping = new Mapping(completeCodeResultList.get(i));
                int score = exactMatchMapping.getBasescore();
                if (score < MIN_SCORE_THRESHOLD) {
                    score = MIN_SCORE_THRESHOLD;
                } else if (score > MAX_SCORE_THRESHOLD) {
                    score = MAX_SCORE_THRESHOLD;
                }
                int codeLenBonus = exactMatchMapping.getCode().length() / exactMatchMapping.getWord().length() * CODE_LENGTH_BONUS_MULTIPLIER;
                exactMatchMapping.setBasescore((score + codeLenBonus) * exactMatchMapping.getWord().length());

                if (DEBUG || dumpRunTimeSuggestion)
                    Log.i(TAG, "addExactMatch() complete code = " + code + "" +
                            ", got exact match  = " + exactMatchMapping.getWord()
                            + " score =" + exactMatchMapping.getScore() + ", basescore=" + exactMatchMapping.getBasescore());
                

                //push the exact match mapping with current code into exact match stack. '15,6,2 Jeremy
                if (exactMatchMapping.getBasescore() > 0) {
                    List<Pair<Mapping, String>> suggestionList = new LinkedList<>();
                    suggestionList.add(new Pair<>(exactMatchMapping, code));
                    suggestionLoL.add(suggestionList);
                }
                i++;
            }
            while (completeCodeResultList.size() > i
                    && completeCodeResultList.get(i).isExactMatchToCodeRecord() && i < 5); //process at most 5 exact match items.

        }

        public void checkRemainingCode(String code) {

            int highestScore = 0, highestRelatedScore = 0;
            //iterate all previous exact match mapping and check for exact match on remaining code.
            for (List<Pair<Mapping, String>> suggestionList : suggestionLoL) {
                for (Pair<Mapping, String> p : suggestionList) {
                    String pCode = p.second;
                    if (pCode.length() < code.length() && code.startsWith(pCode) && code.length() - pCode.length() <= 5) {
                        String remainingCode = code.substring(pCode.length(), code.length());
                        Log.i(TAG, "makeRunTimeSuggestion() working on previous exact match item = " + p.first.getWord() +
                                " with base score = " + p.first.getBasescore() + ", average score = " + p.first.getBasescore() / p.first.getWord().length() +
                                ", remainingCode =" + remainingCode);


                        Pair<List<Mapping>, List<Mapping>> resultPair =  //do remaining code query
                                getMappingByCodeFromCacheOrDB(remainingCode, false);
                        if (resultPair == null) continue;

                        List<Mapping> resultList = resultPair.first;
                        if (resultList.size() > 0
                                && resultList.get(0).isExactMatchToCodeRecord()) {  //remaining code search got exact match
                            Mapping remainingCodeExactMatchMapping = resultList.get(0);
                            Mapping previousMapping = p.first;
                            String phrase = previousMapping.getWord() + remainingCodeExactMatchMapping.getWord();
                            int phraseLen = codePointLength(phrase);
                            if (phraseLen < 2 || remainingCodeExactMatchMapping.getBasescore() < 2)
                                continue;
                            int remainingScore = remainingCodeExactMatchMapping.getBasescore();
                            int codeLenBonus = remainingCodeExactMatchMapping.getCode().length() / remainingCodeExactMatchMapping.getWord().length() * 30;
                            if (remainingScore > 120) remainingScore = 120;
                            remainingScore = remainingScore / remainingCodeExactMatchMapping.getWord().length() + codeLenBonus;

                            int previousScore = previousMapping.getBasescore() / previousMapping.getWord().length();
                            int averageScore = (previousScore + remainingScore) / 2;

                            if (DEBUG || dumpRunTimeSuggestion)
                                Log.i(TAG, "makeRunTimeSuggestion() remaining code = " + remainingCode + "" +
                                        ", got exact match  = " + remainingCodeExactMatchMapping.getWord() + " with base score = "
                                        + remainingScore + " average score =" + averageScore);

                            //verify if the new phrase is in related table.
                            // check up to four characters phrase 1-3, 1-2 , 1-1
                            Mapping relatedMapping = null;
                            for (int i = ((phraseLen < 4) ? phraseLen - 1 : 3); i > 0; i--) {
                                String[] relatedWords = splitRelatedPhraseTail(phrase, i);
                                String pword = relatedWords[0];
                                String cword = relatedWords[1];
                                relatedMapping = dbadapter.isRelatedPhraseExist(pword, cword);
                                if (relatedMapping != null) break;
                            }
                            if (relatedMapping != null
                                    && relatedMapping.getScore() >= highestRelatedScore
                                //&& averageScore > highestScore
                                    ) {
                                Mapping suggestMapping = new Mapping();
                                suggestMapping.setRuntimeBuiltPhraseRecord();
                                suggestMapping.setCode(code);
                                suggestMapping.setWord(phrase);
                                highestRelatedScore = relatedMapping.getBasescore();
                                suggestMapping.setScore(highestRelatedScore);

                                suggestMapping.setBasescore((averageScore + SCORE_ADJUSTMENT_INCREMENT) * phraseLen);
                                suggestionList.add(new Pair<>(suggestMapping, code));
                                if (DEBUG || dumpRunTimeSuggestion)
                                    Log.i(TAG, "makeRunTimeSuggestion()  run-time suggest phrase verified from related table ="
                                            + phrase + "score from related table = " + highestRelatedScore + " , new base score = " + suggestMapping.getBasescore());
                            } else if (highestRelatedScore == 0// no mapping is verified from related table
                                    && averageScore > highestScore) {
                                Mapping suggestMapping = new Mapping();
                                suggestMapping.setRuntimeBuiltPhraseRecord();
                                suggestMapping.setCode(code);
                                suggestMapping.setWord(phrase);
                                highestScore = averageScore;
                                suggestMapping.setBasescore(highestScore * phraseLen);
                                suggestionList.add(new Pair<>(suggestMapping, code));
                                if (DEBUG || dumpRunTimeSuggestion)
                                    Log.i(TAG, "makeRunTimeSuggestion()  run-time suggest phrase =" + phrase
                                            + ", new base score = " + highestScore);
                            }
                        }
                    }
                }
            }
        }

        public void clear() {
            level = 0;
            for (List<Pair<Mapping, String>> item : suggestionLoL) {
                if (item != null) item.clear();
            }
            suggestionLoL.clear();

        }

        public Mapping getBestSuggestion() {
            return null;
        }

    }
    */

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
     * Resets all LIME settings to factory defaults.
     * 
     * <p>This method delegates to LimeDB.resetLimeSetting() to reset all databases
     * (main, emoji, han converter) to factory defaults. This is a destructive operation
     * that will erase all user data including learned mappings and related phrases.
     * 
     * <p>UI components should use this method instead of directly accessing LimeDB.
     */
    public void restoredToDefault() {
        if (dbadapter == null) {
            Log.e(TAG, "resetLimeSetting(): dbadapter is null");
            return;
        }
        dbadapter.restoredToDefault();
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
        // Build WHERE clause for related table
        StringBuilder whereBuilder = new StringBuilder();
        List<String> whereArgsList = new ArrayList<>();
        
        String cword = "";
        if (pword != null && !pword.isEmpty() && codePointLength(pword) > 1) {
            String[] relatedWords = splitLeadingCodePoint(pword);
            pword = relatedWords[0];
            cword = relatedWords[1];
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

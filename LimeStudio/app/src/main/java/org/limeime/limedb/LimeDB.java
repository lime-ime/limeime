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

import androidx.annotation.Nullable;
import androidx.annotation.VisibleForTesting;
import androidx.annotation.WorkerThread;

import android.content.ContentValues;
import android.content.Context;
import android.database.Cursor;
import org.sqlite.database.sqlite.SQLiteDatabase;
import org.sqlite.database.sqlite.SQLiteStatement;
import org.sqlite.database.sqlite.SQLiteException;
import org.sqlite.database.sqlite.SQLiteDatabaseLockedException;
import android.os.CancellationSignal;
import android.os.Looper;
import android.os.OperationCanceledException;
import android.os.SystemClock;
import android.util.Log;
import android.util.Pair;
import android.util.SparseArray;

import org.limeime.BuildConfig;
import org.limeime.PhraseLearning;
import org.limeime.core.LimeEmoji;
import org.limeime.core.LimeCore;
import org.limeime.core.LimeLd;
import org.limeime.core.LimeLearn;
import org.limeime.core.LimeNext;
import org.limeime.core.LimePairs;
import org.limeime.core.LimePhrases;
import org.limeime.core.LimeScores;
import org.limeime.core.LimeText;
import org.limeime.data.ImConfig;
import org.limeime.data.Record;
import org.limeime.global.LIME;
import org.limeime.R;
import org.limeime.data.ChineseSymbol;
import org.limeime.data.Keyboard;
import org.limeime.data.Mapping;
import org.limeime.data.PhoneticKeyboardType;
import org.limeime.data.Related;
import org.limeime.global.LIMEPreferenceManager;
import org.limeime.global.LIMEProgressListener;
import org.limeime.global.LIMEUtilities;

import java.io.BufferedInputStream;
import java.io.BufferedReader;
import java.io.BufferedWriter;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStreamWriter;
import java.io.Writer;
import java.nio.ByteBuffer;
import java.nio.charset.CharacterCodingException;
import java.nio.charset.CharsetDecoder;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.Date;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedList;
import java.util.Iterator;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.locks.ReentrantReadWriteLock;
import java.util.function.BiFunction;
import java.util.function.Supplier;
import java.util.zip.ZipFile;

/**
 * Main database helper class for LIME Input Method Engine.
 * 
 * <p>This class manages all database operations for the LIME IME, including:
 * <ul>
 *   <li>Mapping file loading and storage</li>
 *   <li>Code-to-word query operations</li>
 *   <li>Related phrase management</li>
 *   <li>Input method (IM) and keyboard configuration</li>
 *   <li>User dictionary operations</li>
 *   <li>Database backup and restore</li>
 * </ul>
 * 
 * <p>The database uses a shared static connection that is accessible by both
 * DBServer and SearchServer instances. The connection is managed through
 * {@link #openDBConnection(boolean)} and can be held during maintenance operations
 * to prevent concurrent access.
 * 
 * <p>Key features:
 * <ul>
 *   <li>Supports multiple input methods (phonetic, dayi, array, cj, etc.)</li>
 *   <li>Provides code remapping for different keyboard layouts</li>
 *   <li>Manages related phrase learning and suggestions</li>
 *   <li>Includes blacklist caching for invalid codes</li>
 * </ul>
 * 
 * @author The LimeIME Open Source Project
 * @version 3.0+
 * @since API Level 21
 */
public class LimeDB extends LimeSQLiteOpenHelper {

    private static final boolean DEBUG = false;
    private static String TAG = "LimeDB";

    private static String[] splitLeadingCodePoint(String text) {
        if (text == null || text.isEmpty()) {
            return new String[]{text, ""};
        }
        int end = text.offsetByCodePoints(0, 1);
        return new String[]{text.substring(0, end), text.substring(end)};
    }

    private static String codePointSubstring(String text, int beginCodePoint, int endCodePoint) {
        int begin = text.offsetByCodePoints(0, beginCodePoint);
        int end = text.offsetByCodePoints(0, endCodePoint);
        return text.substring(begin, end);
    }

    private static SQLiteDatabase db = null;  //Jeremy '12,5,1 add static modifier. Shared db instance for dbserver and searchserver
    private final static int DATABASE_VERSION = 105;
    // Scored English dictionary payload (docs/ENG_AUTO_COMPLETION.md). Self-versioned via
    // an im(code='dictionary', title='version') row — independent of DATABASE_VERSION.
    private final static String DICTIONARY_DATA_VERSION = "1.0";
    private final static String DICTIONARY_TABLE = "dictionary";
    private final static String DICTIONARY_PAYLOAD_TABLE = "dictionary_data";
    /** The words after a commit come from lime-core. It needs {@link FirstStart#enabled} too. See LIME7.md. */
    public static volatile boolean nextOfCore = BuildConfig.LIME7;
    /** Each new use and each new file. {@link LimeEmoji} then gets the uses again. All objects of this class have the same file. */
    private static final AtomicInteger EMOJI_CHANGES = new AtomicInteger();
    private static final Object EMOJI_USES = new Object();
    private static volatile int knownEmojiChanges = -1;
    private final static String EMOJI_TABLE_DATA = "emoji_data";
    private final static String EMOJI_TABLE_FTS = "emoji_fts";
    private final static String EMOJI_TABLE_USER = "emoji_user";

    //Jeremy '15, 6, 1 between search clause without using related column for better sorting order.

    //private final static Boolean fuzzySearch = false;
    // hold database connection when database is in maintainable. Jeremy '15,5,23
    private static volatile boolean databaseOnHold = false;

    /**
     * All who write share it, and the one who closes the file takes it alone. close() alone does not wait for a
     * write of another thread, and its learning would be lost. Take it before the monitor of an instance, never after.
     */
    private static final ReentrantReadWriteLock FILE_LOCK = new ReentrantReadWriteLock();
    /** See {@link #learnInOrder}. One for all, because all use the same file. */
    private static final ExecutorService PICKS = Executors.newSingleThreadExecutor(work -> new Thread(work, "LimeDB picks"));
    /** Long enough for a replacement of the file, and short enough for Android. */
    private static final int MAIN_THREAD_WAIT_SECONDS = 3;

    /** What a write does to the tables of the input methods. During ROWS, the search of lime-core does not wait for the database. */
    private enum Change {ROWS, SCORES, NONE}

    private static final AtomicInteger LONG_WRITES = new AtomicInteger();
    /** So many wait for {@link #FILE_LOCK} to close the file. The first start then stops. */
    private static final AtomicInteger CLOSINGS = new AtomicInteger();
    private static final Set<CancellationSignal> READS = ConcurrentHashMap.newKeySet();
    /** One for all, because all use the same file. */
    private static final LdSearch LD_SEARCH = new LdSearch(LimeDB::readNow);

    //Jeremy '11,8,5
    private final static String INITIAL_RESULT_LIMIT = "15";
    private final static String FINAL_RESULT_LIMIT = "210";
    /** The results for each key. The candidate view asks for more while the user scrolls: first {@link #LONG_LIST}, then four times as many. */
    @VisibleForTesting
    public static final int SHORT_LIST = 50;
    @VisibleForTesting
    public static final int LONG_LIST = 200;
    /** Only for tests: between the question where a pair goes and the write, and after a write that found the database busy */
    @VisibleForTesting
    public static volatile Runnable beforePairWriteForTesting, pairWriteIsBusyForTesting;

    /** The write found the database busy. */
    private static final int IS_BUSY = -2;

    private static void run(Runnable hook) {
        if (hook != null) hook.run();
    }
    /** The keys of the last long list that was not complete, and its length */
    private String longKeys = "";
    private int longMost;
    //private final static int INITIAL_RELATED_LIMIT = 5;
    /** The line above the list shows the key names of the whole input. It is LONGEST_INPUT of lime-core, and the same on the iPhone. */
    @VisibleForTesting
    public static final int COMPOSING_CODE_LENGTH_LIMIT = 200;
    //private final static int BETWEEN_SEARCH_WAY_BACK_LEVELS = 5; //Jeremy '15,6,30

    public enum EmojiLocale {
        EN,
        TW
    }

    /** Database column name for record ID */
    public final static String FIELD_ID = "_id";
    /** Database column name for input code */
    public final static String FIELD_CODE = "code";
    /** Database column name for output word */
    public final static String FIELD_WORD = "word";
    /** Database column name for related words list */
    public final static String FIELD_RELATED = LIME.DB_TABLE_RELATED;
    /** Database column name for user score */
    public final static String FIELD_SCORE = "score";
    /** The name for {@link LearnedWords#uses} in the queries here */
    private static final String FIELD_USES = "uses";
    /** Database column name for base frequency score from han converter */
    public final static String FIELD_BASESCORE = "basescore"; //jeremy '11,9,8 base frequency got from han converter when table loading.
    /** Database column name for phonetic code without tone symbols */
    public final static String FIELD_NO_TONE_CODE = "code3r";

    //public final static String FIELD_DIC_id = "_id";
    //public final static String FIELD_DIC_pcode = "pcode";
    /** Database column name for parent word in related phrase table */
    public final static String FIELD_DIC_pword = "pword";
    //public final static String FIELD_DIC_ccode = "ccode";
    /** Database column name for child word in related phrase table */
    public final static String FIELD_DIC_cword = "cword";
    //public final static String FIELD_DIC_score = "score";
    //public final static String FIELD_DIC_is = "isDictionary";

    // for keyToChar
    private final static String DAYI_KEY = "1234567890qwertyuiopasdfghjkl;zxcvbnm,./";
    private final static String DAYI_CHAR =
            "言|牛|目|四|王|門|田|米|足|金|石|山|一|工|糸|火|艸|木|口|耳|人|革|日|土|手|鳥|月|立|女|虫|心|水|鹿|禾|馬|魚|雨|力|舟|竹";
    private final static String ARRAY_KEY = "qazwsxedcrfvtgbyhnujmik,ol.p;/";
    // Arrow glyphs (⇡/⇣) match the array keyboard layout in lime_array.xml.
    private final static String ARRAY_CHAR =
            "1⇡|1-|1⇣|2⇡|2-|2⇣|3⇡|3-|3⇣|4⇡|4-|4⇣|5⇡|5-|5⇣|6⇡|6-|6⇣|7⇡|7-|7⇣|8⇡|8-|8⇣|9⇡|9-|9⇣|0⇡|0-|0⇣";
    private final static String BPMF_KEY = "1qaz2wsx3edc4rfv5tgb6yhn7ujm8ik,9ol.0p;/-";
    private final static String BPMF_CHAR =
            "ㄅ|ㄆ|ㄇ|ㄈ|ㄉ|ㄊ|ㄋ|ㄌ|ˇ|ㄍ|ㄎ|ㄏ|ˋ|ㄐ|ㄑ|ㄒ|ㄓ|ㄔ|ㄕ|ㄖ|ˊ|ㄗ|ㄘ|ㄙ|˙|ㄧ|ㄨ|ㄩ|ㄚ|ㄛ|ㄜ|ㄝ|ㄞ|ㄟ|ㄠ|ㄡ|ㄢ|ㄣ|ㄤ|ㄥ|ㄦ";

    // LIME DB 105 prep: array/phonetic default imkeys/imkeynames written into the im table on
    // import/backfill. Distinct from ARRAY_KEY/ARRAY_CHAR and BPMF_KEY/BPMF_CHAR above — those
    // are the runtime physical-key->radical maps used by keyToKeyName/getKeyRemapString, these
    // are the stored-metadata defaults (not identical to the runtime maps), so they get their
    // own constants rather than reusing ARRAY_KEY/ARRAY_CHAR/BPMF_KEY/BPMF_CHAR. Single source
    // of truth for both the importer (importTxtTable -> applyStandardIMKeyDefaults) and the
    // restore-backfill path (ensureStandardIMKeyMetadata). Values copied byte-for-byte from the
    // former inline literals; mirrors iOS ARRAY_IMKEYS/ARRAY_IMKEYNAMES/BPMF_IMKEYS/BPMF_IMKEYNAMES.
    private final static String ARRAY_IMKEYS = "abcdefghijklmnopqrstuvwxyz./;,?*#1#2#3#4#5#6#7#8#9#0";
    private final static String ARRAY_IMKEYNAMES =
            "1-|5⇣|3⇣|3-|3⇡|4-|5-|6-|8⇡|7-|8-|9-|7⇣|6⇣|9⇡|0⇡|1⇡|4⇡|2-|5⇡|7⇡|4⇣|2⇡|2⇣|6⇡|1⇣|9⇣|0⇣|0-|8⇣|？|＊|1|2|3|4|5|6|7|8|9|0";
    private final static String BPMF_IMKEYS = ",-./0123456789;abcdefghijklmnopqrstuvwxyz'[]\\=<>?:\"{}|~!@#$%^&*()_+";
    private final static String BPMF_IMKEYNAMES =
            "ㄝ|ㄦ|ㄡ|ㄥ|ㄢ|ㄅ|ㄉ|ˇ|ˋ|ㄓ|ˊ|˙|ㄚ|ㄞ|ㄤ|ㄇ|ㄖ|ㄏ|ㄎ|ㄍ|ㄑ|ㄕ|ㄘ|ㄛ|ㄨ|ㄜ|ㄠ|ㄩ|ㄙ|ㄟ|ㄣ|ㄆ|ㄐ|ㄋ|ㄔ|ㄧ|ㄒ|ㄊ|ㄌ|ㄗ|ㄈ|、|「|」|＼|＝|，|。|？|：|；|『|』|│|～|！|＠|＃|＄|％|︿|＆|＊|（|）|－|＋";

    // LIME DB 105 goal 1: known standard-table set for ensureStandardIMKeyMetadata() /
    // applyStandardIMKeyDefaults(). array10/custom/pinyin/imported-user tables are
    // intentionally excluded — array10 has no keyname conversion by design (only an
    // ARRAY10_KEY-equivalent physical map exists, no keynames), the others have no built-in
    // key map. Mirrors iOS LimeDB.STANDARD_IM_TABLES.
    private final static String[] STANDARD_IM_TABLES = {
            LIME.DB_TABLE_DAYI, LIME.DB_TABLE_CJ, LIME.DB_TABLE_CJ4, LIME.DB_TABLE_CJ5,
            LIME.DB_TABLE_ECJ, LIME.DB_TABLE_SCJ, LIME.DB_TABLE_ARRAY, LIME.DB_TABLE_EZ,
            LIME.DB_TABLE_PHONETIC
    };

    private final static String SHIFTED_NUMBERIC_KEY = "!@#$%^&*()";
    private final static String SHIFTED_NUMBERIC_KEY_REMAP = "1234567890";

    private final static String SHIFTED_SYMBOL_KEY = "<>?_:+\"";
    private final static String SHIFTED_SYMBOL_KEY_REMAP = ",./-;='";

    private final static String ETEN_KEY = "abcdefghijklmnopqrstuvwxyz12347890-=;',./!@#$&*()<>?_+:\"";
    private final static String ETEN_KEY_REMAP = "81v2uzrc9bdxasiqoknwme,j.l7634f0p;/-yh5tg7634f0p;5tg/yh-";
    private final static String ETEN_CHAR =
            "ㄚ|ㄅ|ㄒ|ㄉ|ㄧ|ㄈ|ㄐ|ㄏ|ㄞ|ㄖ|ㄎ|ㄌ|ㄇ|ㄋ|ㄛ|ㄆ|ㄟ|ㄜ|ㄙ|ㄊ|ㄩ|ㄍ|ㄝ|ㄨ|ㄡ|ㄠ" +
                    "|˙|ˊ|ˇ|ˋ|ㄑ|ㄢ|ㄣ|ㄤ|ㄥ|ㄦ|ㄗ|ㄘ|ㄓ|ㄔ|ㄕ|˙|ˊ|ˇ|ˋ|ㄑ|ㄢ|ㄣ|ㄤ|ㄓ|ㄔ|ㄕ|ㄥ|ㄦ|ㄗ|ㄘ";

    private final static String ETEN26_KEY = "qazwsxedcrfvtgbyhnujmikolp,.";
    private final static String ETEN26_KEY_REMAP_INITIAL = "y8lhnju2vkzewr1tcsmba9dixq<>";
    private final static String ETEN26_KEY_REMAP_FINAL = "y8lhnju7vk6ewr1tcsm3a94ixq<>";
    private final static String ETEN26_CHAR_INITIAL =
            "(ㄗ/ㄟ)|ㄚ|ㄠ|(ㄘ/ㄝ)|ㄙ|ㄨ|ㄧ|ㄉ|(ㄕ/ㄒ)|ㄜ|ㄈ|(ㄍ/ㄑ)|(ㄊ/ㄤ)|(ㄐ/ㄓ)|ㄅ|ㄔ|(ㄏ/ㄦ)|(ㄋ/ㄣ)|ㄩ|ㄖ|(ㄇ/ㄢ)|ㄞ|ㄎ|ㄛ|(ㄌ/ㄥ)|(ㄆ/ㄡ)|，|。";
    private final static String ETEN26_CHAR_FINAL =
            "(ㄗ/ㄟ)|ㄚ|ㄠ|(ㄘ/ㄝ)|ㄙ|ㄨ|ㄧ|˙|(ㄕ/ㄒ)|ㄜ|ˊ|(ㄍ/ㄑ)|(ㄊ/ㄤ)|(ㄐ/ㄓ)|ㄅ|ㄔ|(ㄏ/ㄦ)|(ㄋ/ㄣ)|ㄩ|ˇ|(ㄇ/ㄢ)|ㄞ|ˋ|ㄛ|(ㄌ/ㄥ)|(ㄆ/ㄡ)|，|。";

    private final static String HSU_KEY = "azwsxedcrfvtgbyhnujmikolpq,.";
    private final static String HSU_KEY_REMAP_INITIAL = "hylnju2vbzfwe18csm5a9d.xq`<>";
    private final static String HSU_KEY_REMAP_FINAL = "hyl7ju6vb3fwe18csm4a9d.xq`<>";
    private final static String HSU_CHAR_INITIAL =
            "(ㄘ/ㄟ)|ㄗ|ㄠ|ㄙ|ㄨ|(ㄧ/ㄝ)|ㄉ|(ㄕ/ㄒ)|ㄖ|ㄈ|(ㄔ/ㄑ)|ㄊ|(ㄍ/ㄜ)|ㄅ|ㄚ|(ㄏ/ㄛ)|(ㄋ/ㄣ)|ㄩ|(ㄐ/ㄓ)|(ㄇ/ㄢ)|ㄞ|(ㄎ/ㄤ)|ㄡ|(ㄌ/ㄥ/ㄦ)|ㄆ|q|，|。";
    private final static String HSU_CHAR_FINAL =
            "(ㄘ/ㄟ)|ㄗ|ㄠ|(ㄙ/˙)|ㄨ|(ㄧ/ㄝ)|(ㄉ/ˊ)|(ㄕ/ㄒ)|ㄖ|(ㄈ/ˇ)|(ㄔ/ㄑ)|ㄊ|(ㄍ/ㄜ)|ㄅ|ㄚ|(ㄏ/ㄛ)|(ㄋ/ㄣ)|ㄩ|(ㄐ/ㄓ/ˋ)|(ㄇ/ㄢ)|ㄞ|(ㄎ/ㄤ)|ㄡ|(ㄥ/ㄦ)|ㄆ|q|，|。";

    private final static String CJ_KEY = "qwertyuiopasdfghjklzxcvbnm";
    private final static String CJ_CHAR = "手|田|水|口|廿|卜|山|戈|人|心|日|尸|木|火|土|竹|十|大|中|重|難|金|女|月|弓|一";

    // EZ (輕鬆輸入法) key→radical map. The 46 character roots from the shipped ez.limedb
    // im config; symbol/punctuation keys (which carry fullwidth-symbol labels, not roots)
    // are omitted.
    private final static String EZ_KEY = "',-./0123456789;=abcdefghijklmnopqrstuvwxyz[\\`";
    private final static String EZ_CHAR = "⺃|⼃|儿|㇏|⼛|鳥|⼁|車|糸|言|貝|雨|⼧|八|耳|寸|母|日|月|金|木|水|火|土|竹|戈|十|大|中|一|弓|人|心|手|口|尸|廾|山|女|田|乂|⼂|辶|⼕|的|厂";

    // The candidate search, the cache and the screen use these at the same time. A map inside never changes after its put.
    private final Map<String, HashMap<String, String>> keysDefMap = new ConcurrentHashMap<>();
    private final Map<String, HashMap<String, String>> keysReMap = new ConcurrentHashMap<>();

    private volatile String lastCode = "";
    /** The reading of the first result for {@link #lastCode}, in standard keys. Only with {@link #hasTwoMeanings}. */
    private volatile String lastReading;

    private File filename = null;
    private String tableName = "custom";

      private int count = 0;
    // Jeremy '15,5,23 for new progress listener progress status update
    private int progressPercentageDone = 0;
    private String progressStatus;

    private boolean finish = false;

    private boolean isPhysicalKeyboardPressed = false;

    private final LIMEPreferenceManager mLIMEPref;

    private final Context mContext;

    private Thread importThread = null;
    private Thread exportThread = null;
    private volatile boolean threadAborted = false;

    /** The last text import replaced its table. */
    private volatile boolean importSucceeded = false;

    /** For {@link #getBaseScore} */
    private final Object scoresLock = new Object();
    private LimeScores scores;
    private boolean scoresOpened;
    private final int SLEEP_DELAY_100_MS = 100;
    /**
     * Initializes the LIME database with the given context.
     *
     * <p>This constructor:
     * <ul>
     *   <li>Initializes the SQLite database helper</li>
     *   <li>Creates a LIMEPreferenceManager instance</li>
     *   <li>Opens the database connection</li>
     * </ul>
     *
     * <p>The database connection is opened immediately in the constructor to ensure
     * it's ready for use. The connection is shared statically across all LimeDB instances.
     *
     * @param context The Android context for accessing preferences and resources
     */
    public LimeDB(Context context) {

        super(context, LIME.DATABASE_NAME, DATABASE_VERSION);
        this.mContext = context;

        mLIMEPref = new LIMEPreferenceManager(mContext.getApplicationContext());




        if (FirstStart.enabled) SuppliedDatabase.load(mContext);
        // Jeremy '12,4,7 open DB connection in constructor
        // Reuse a healthy shared connection; openDBConnection(false) now verifies
        // the handle before reusing it and reopens stale handles.
        openDBConnection(false);
        ensureCurrentDatabase();

    }

    /**
     * Sets the finish flag indicating whether file loading is complete.
     * 
     * <p>This flag is used internally during file loading operations to track
     * completion status. It's set to true when loading completes successfully.
     * 
     * @param value true if loading is complete, false otherwise
     */
    public void setFinish(boolean value) {
        this.finish = value;
    }

    /**
     * Sets the filename for the mapping file to be loaded into the database.
     * 
     * <p>This method is called by DBServer before importing a text mapping file.
     * The file will be processed by {@link #importTxtTable(String, LIMEProgressListener)}.
     * 
     * @param filename The file to load, or null to clear the filename
     */
    public void setFilename(File filename) {
        this.filename = filename;
    }

    /**
     * Sets the table name for word mapping queries.
     * 
     * <p>This method is called by LIMEService to set the active input method table.
     * All subsequent queries will use this table name unless explicitly overridden.
     * 
     * <p>The table name must be valid according to {@link #isValidTableName(String)}
     * to prevent SQL injection attacks.
     * 
     * @param tableName The table name to use for queries (e.g., LIME.DB_TABLE_PHONETIC, LIME.DB_TABLE_DAYI, "custom")
     */
    public void setTableName(String tableName) {
        this.tableName = tableName;
        //checkLengthColumn(tableName);
        if (DEBUG) {
            Log.i(TAG, "settTableName(), tableName:" + tableName + " this.tableName:"
                    + this.tableName);
        }
    }

    /**
     * Safely retrieves a String value from a Cursor by column name.
     * 
     * <p>This helper method prevents IndexOutOfBoundsException when a column
     * doesn't exist in the cursor. Returns an empty string if the column is missing.
     * 
     * @param cursor The Cursor to read from
     * @param columnName The name of the column to retrieve
     * @return The string value, or empty string if column doesn't exist
     */
    private String getCursorString(Cursor cursor, String columnName) {
        if (columnName == null) {
            return ""; // defensive: avoid passing null into SQLiteCursor.getColumnIndex
        }
        int index = cursor.getColumnIndex(columnName);
        if (index != -1) {
            String value = cursor.getString(index);
            return (value != null) ? value : ""; // Return empty string if column value is NULL
        }
        return ""; // Return empty string if column is missing
    }

    /**
     * Safely retrieves an integer value from a Cursor by column name.
     * 
     * <p>This helper method prevents IndexOutOfBoundsException when a column
     * doesn't exist in the cursor. Returns 0 if the column is missing.
     * 
     * @param cursor The Cursor to read from
     * @param columnName The name of the column to retrieve
     * @return The integer value, or 0 if column doesn't exist
     */
    private int getCursorInt(Cursor cursor, String columnName) {
        if (columnName == null) {
            return 0; // defensive: avoid passing null into SQLiteCursor.getColumnIndex
        }
        int index = cursor.getColumnIndex(columnName);
        if (index != -1) {
            return cursor.getInt(index);
        }
        return 0; // Return 0 if column is missing
    }

    /** All columns of an input table, and how often the user picked each row. Only lime-core writes this number. */
    private String[] columnsWithUses(String table) {
        if (LIME.DB_TABLE_IM.equals(table) || LIME.DB_TABLE_KEYBOARD.equals(table)) return null; // They have no score.
        return new String[]{table + ".*", LearnedWords.uses(db, table) + " AS " + FIELD_USES};
    }

    // ==================== Cursor to Object Conversion ====================

    /**
     * Creates a Record object from current cursor row.
     * 
     * <p>This method reads the current row from the cursor and creates
     * a Record object with the column values. The cursor should be
     * positioned at the desired row before calling this method.
     * 
     * @param cursor The Cursor positioned at the desired row
     * @return A new Record object populated with cursor data
     */
    public Record recordFromCursor(Cursor cursor) {
        Record record = new Record();
        record.setId(getCursorString(cursor, LIME.DB_COLUMN_ID));
        record.setCode(getCursorString(cursor, LIME.DB_COLUMN_CODE));
        record.setCodeorig(getCursorString(cursor, LIME.DB_COLUMN_CODE)); // getCode() makes it lower case.
        record.setCode3r(getCursorString(cursor, LIME.DB_COLUMN_CODE3R));
        record.setWord(getCursorString(cursor, LIME.DB_COLUMN_WORD));
        record.setRelated(getCursorString(cursor, LIME.DB_COLUMN_RELATED));
        record.setScore(getCursorInt(cursor, cursor.getColumnIndex(FIELD_USES) < 0 ? LIME.DB_COLUMN_SCORE : FIELD_USES));
        record.setBasescore(getCursorInt(cursor, LIME.DB_COLUMN_BASESCORE));
        return record;
    }

    /**
     * Converts a Cursor to a List of Record objects.
     * 
     * <p>This method iterates through all rows in the cursor and creates
     * Record objects for each row. The cursor is closed after processing.
     * 
     * @param cursor The Cursor containing database query results
     * @return List of Record objects
     */
    public List<Record> recordListFromCursor(Cursor cursor) {
        List<Record> list = new ArrayList<>();
        cursor.moveToFirst();
        while (!cursor.isAfterLast()) {
            list.add(recordFromCursor(cursor));
            cursor.moveToNext();
        }
        cursor.close();
        return list;
    }

    /**
     * Creates a Related object from current cursor row (for related table).
     * 
     * <p>This method reads from the related table columns (pword, cword, userscore).
     * 
     * @param cursor The Cursor positioned at the desired row
     * @return A new Related object populated with cursor data
     */
    public Related relatedFromCursor(Cursor cursor) {
        Related record = new Related();
        record.setId(getCursorString(cursor, LIME.DB_RELATED_COLUMN_ID));
        record.setPword(getCursorString(cursor, LIME.DB_RELATED_COLUMN_PWORD));
        record.setCword(getCursorString(cursor, LIME.DB_RELATED_COLUMN_CWORD));
        record.setUserscore(getCursorInt(cursor, LIME.DB_RELATED_COLUMN_USERSCORE));
        record.setBasescore(getCursorInt(cursor, LIME.DB_RELATED_COLUMN_BASESCORE));
        return record;
    }

    /**
     * Converts a Cursor to a List of Related objects.
     * 
     * @param cursor The Cursor containing database query results from related table
     * @return List of Related objects
     */
    public List<Related> relatedListFromCursor(Cursor cursor) {
        List<Related> list = new ArrayList<>();
        cursor.moveToFirst();
        while (!cursor.isAfterLast()) {
            list.add(relatedFromCursor(cursor));
            cursor.moveToNext();
        }
        cursor.close();
        return list;
    }

    /**
     * Validates table name against whitelist to prevent SQL injection.
     * 
     * <p>This method checks if the provided table name is in the whitelist of
     * valid table names. It also supports backup table patterns (e.g., "phonetic_user").
     * 
     * <p>Valid table names include standard IM tables (phonetic, dayi, array, etc.),
     * system tables (related, im, keyboard), and backup tables ending with "_user".
     * 
     * @param tableName The table name to validate
     * @return true if table name is valid and safe to use, false otherwise
     */
    public boolean isValidTableName(String tableName) {
        if (tableName == null || tableName.isEmpty()) {
            return false;
        }
        // Whitelist of valid table names
        String[] validTables = {
            LIME.DB_TABLE_ARRAY, LIME.DB_TABLE_ARRAY10,
            LIME.DB_TABLE_CJ, LIME.DB_TABLE_CJ4, LIME.DB_TABLE_CJ5, LIME.DB_TABLE_CUSTOM,
            LIME.DB_TABLE_DAYI, LIME.DB_TABLE_ECJ, LIME.DB_TABLE_EZ,
            LIME.DB_TABLE_HS, LIME.DB_TABLE_PHONETIC, LIME.DB_TABLE_PINYIN,
            LIME.DB_TABLE_SCJ, LIME.DB_TABLE_TRICODE, LIME.DB_TABLE_WB,
            LIME.DB_TABLE_IMTABLE2, LIME.DB_TABLE_IMTABLE3, LIME.DB_TABLE_IMTABLE4,
            LIME.DB_TABLE_IMTABLE5, LIME.DB_TABLE_IMTABLE6, LIME.DB_TABLE_IMTABLE7,
            LIME.DB_TABLE_IMTABLE8, LIME.DB_TABLE_IMTABLE9, LIME.DB_TABLE_IMTABLE10,
            LIME.DB_TABLE_RELATED, LIME.DB_TABLE_IM, LIME.DB_TABLE_KEYBOARD
        };
        // Check exact match
        for (String validTable : validTables) {
            if (validTable.equals(tableName)) {
                return true;
            }
        }
        // Check for backup table pattern: "tableName_user" where tableName is valid
        if (tableName.endsWith("_user")) {
            String baseTable = tableName.substring(0, tableName.length() - 5);
            for (String validTable : validTables) {
                if (validTable.equals(baseTable)) {
                    return true;
                }
            }
        }
        return false;
    }

    /**
     * Returns the default soft-keyboard code for a text-imported IM table.
     * Keep this in sync with the iOS LimeDB defaultKeyboardCodeForImportedIM mapping.
     */
    public String getDefaultKeyboardCodeForImportedIM(String tableName) {
        if (tableName == null || tableName.isEmpty()) {
            return getFallbackDefaultKeyboardCode();
        }
        switch (tableName) {
            case LIME.DB_TABLE_PHONETIC:
                return resolvePhoneticKeyboardCode();
            case LIME.DB_TABLE_DAYI:
                return "dayisym";
            case LIME.DB_TABLE_CJ:
            case LIME.DB_TABLE_CJ4:
            case LIME.DB_TABLE_CJ5:
            case LIME.DB_TABLE_ECJ:
            case LIME.DB_TABLE_SCJ:
                return "cjnum";
            case LIME.DB_TABLE_ARRAY:
                return "arraynum";
            case LIME.DB_TABLE_ARRAY10:
                return "phonenum";
            case LIME.DB_TABLE_WB:
                return "wb";
            case LIME.DB_TABLE_HS:
                return "hs";
            case LIME.DB_TABLE_EZ:
                return "ez";
            case LIME.DB_TABLE_PINYIN:
            case LIME.DB_TABLE_CUSTOM:
                return "limenum";
            case LIME.DB_TABLE_TRICODE:
                return "limenumsym2";
            default:
                return getFallbackDefaultKeyboardCode();
        }
    }

    private String resolvePhoneticKeyboardCode() {
        String selectedPhoneticKeyboardType = mLIMEPref != null
                ? mLIMEPref.getPhoneticKeyboardType()
                : LIME.DB_TABLE_PHONETIC;
        switch (selectedPhoneticKeyboardType) {
            case LIME.DB_TABLE_PHONETIC:
                return LIME.DB_TABLE_PHONETIC;
            case LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN:
                return "phoneticet41";
            case LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN26:
            case LIME.IM_PHONETIC_KEYBOARD_HSU:
                // #191: always the 5-row limenum English face; the 4-row LIME
                // keyboard stays available via the per-IM keyboard picker.
                return "limenum";
            case "eten26_symbol":
                return "et26";
            case "hsu_symbol":
                return LIME.IM_PHONETIC_KEYBOARD_HSU;
            default:
                return LIME.DB_TABLE_PHONETIC;
        }
    }

    private String getFallbackDefaultKeyboardCode() {
        return isNumberRowInEnglishEnabled(true) ? "limenum" : "lime";
    }

    private boolean isNumberRowInEnglishEnabled(boolean defaultValue) {
        return mLIMEPref != null ? mLIMEPref.getParameterBoolean("number_row_in_english", defaultValue) : defaultValue;
    }


    /**
     * Gets the current table name used for queries.
     * 
     * @return The current table name, or "custom" if not set
     */
    public String getTableName() {
        return this.tableName;
    }


    /**
     * Handles database schema upgrades when the database version changes.
     * 
     * <p>Currently, all upgrade code has been removed. This method logs the
     * version change but does not perform any migration. Future upgrades
     * should be implemented here if needed.
     * 
     * @param dbin The database to upgrade
     * @param oldVersion The old database version
     * @param newVersion The new database version
     */
    @Override
    public void onUpgrade(SQLiteDatabase dbin, int oldVersion, int newVersion) {

        Log.i(TAG, "OnUpgrade() db old version = " + oldVersion + ", new version = " + newVersion);
        if (oldVersion < 102) {
            long startTime = System.currentTimeMillis();
            ContentValues cv = new ContentValues();
            cv.put(LIME.DB_KEYBOARD_COLUMN_CODE, "wb");
            cv.put(LIME.DB_KEYBOARD_COLUMN_NAME, "筆順五碼");
            cv.put(LIME.DB_KEYBOARD_COLUMN_DESC, "筆順五碼建盤");
            cv.put(LIME.DB_KEYBOARD_COLUMN_TYPE, "phone");
            cv.put(LIME.DB_KEYBOARD_COLUMN_IMAGE, "wb_keyboard_preview");
            cv.put(LIME.DB_KEYBOARD_COLUMN_IMKB, "lime_wb");
            cv.put(LIME.DB_KEYBOARD_COLUMN_IMSHIFTKB, "lime_wb");
            cv.put(LIME.DB_KEYBOARD_COLUMN_ENGKB, "lime_abc");
            cv.put(LIME.DB_KEYBOARD_COLUMN_ENGSHIFTKB, "lime_abc_shift");
            cv.put(LIME.DB_KEYBOARD_COLUMN_SYMBOLKB, "symbols");
            cv.put(LIME.DB_KEYBOARD_COLUMN_SYMBOLSHIFTKB, "symbols_shift");
            cv.put(LIME.DB_KEYBOARD_COLUMN_DISABLE, false);
            dbin.insert(LIME.DB_TABLE_KEYBOARD, null, cv);

            cv.clear();
            cv.put(LIME.DB_KEYBOARD_COLUMN_CODE, "hs");
            cv.put(LIME.DB_KEYBOARD_COLUMN_NAME, "華象直覺");
            cv.put(LIME.DB_KEYBOARD_COLUMN_DESC, "華象直覺建盤");
            cv.put(LIME.DB_KEYBOARD_COLUMN_TYPE, "phone");
            cv.put(LIME.DB_KEYBOARD_COLUMN_IMAGE, "hs_keyboard_preview");
            cv.put(LIME.DB_KEYBOARD_COLUMN_IMKB, "lime_hs");
            cv.put(LIME.DB_KEYBOARD_COLUMN_IMSHIFTKB, "lime_hs_shift");
            cv.put(LIME.DB_KEYBOARD_COLUMN_ENGKB, "lime_abc");
            cv.put(LIME.DB_KEYBOARD_COLUMN_ENGSHIFTKB, "lime_abc_shift");
            cv.put(LIME.DB_KEYBOARD_COLUMN_SYMBOLKB, "symbols");
            cv.put(LIME.DB_KEYBOARD_COLUMN_SYMBOLSHIFTKB, "symbols_shift");
            cv.put(LIME.DB_KEYBOARD_COLUMN_DISABLE, false);
            dbin.insert(LIME.DB_TABLE_KEYBOARD, null, cv);

            long endTime = System.currentTimeMillis();
            Log.i(TAG, "OnUpgrade() upgrade database to verser 102.  Elapsed time = " + (endTime - startTime) + "ms.");
        }
        // The English dictionary is not here: it has its own version row in the table im, because a restored database can claim a
        // current version with an old dictionary (#88). refreshDictionaryDataIfNeeded() looks at each start.
        if (oldVersion < 104) {
            ensureCj4Schema(dbin);
        }
        // LIME DB 105 goal 2: the post-104 schema/keyboard repairs (cj4/tricode schema and the
        // computernum / cangjie-semicolon / limenumsym2 keyboards) plus the standard-IM
        // imkeys/imkeynames backfill become a ONE-TIME, version-gated migration. SQLiteOpenHelper
        // runs onUpgrade only when the stored version < DATABASE_VERSION and stamps the version
        // itself afterwards, so a 105 stamp GUARANTEES the DB is complete. That guarantee lets the
        // every-load net in ensureCurrentDatabase() be removed (the bundled seed ships at 104 so a
        // fresh install completes here; a restore of any pre-105 backup re-runs onUpgrade).
        if (oldVersion < 105) {
            ensureCj4Schema(dbin);
            ensureTricodeSchema(dbin);
            ensureComputerNumKeyboard(dbin);
            ensureCangjieSemicolonKeyboards(dbin);
            ensureLimeNumSym2Keyboard(dbin);
            ensureStandardIMKeyMetadata(dbin);
        }

    }



    /**
     * Checks and updates the related table structure if needed.
     * 
     * <p>This method ensures the related table has the required columns and indexes:
     * <ul>
     *   <li>Adds basescore column if missing</li>
     *   <li>Creates pword index if missing</li>
     *   <li>Creates cword index if missing</li>
     * </ul>
     * 
     * <p>This is typically called during database initialization or upgrade.
     */
    public void checkAndUpdateRelatedTable() {
        // Check related table structure
        String CHECK_RELATED = "SELECT basescore FROM " + LIME.DB_TABLE_RELATED;


        // If system can find the score field which means the table still use old schema
        try (Cursor cursor = rawQuery(CHECK_RELATED)) {
            if (cursor == null || !cursor.moveToFirst()) {
                try {

                    String add_column = "ALTER TABLE " + LIME.DB_TABLE_RELATED + " ADD ";
                    add_column += LIME.DB_RELATED_COLUMN_BASESCORE + " INTEGER";

                    db.execSQL(add_column);

                    // Download and restore related DB
                } catch (SQLiteException e) {
                    Log.e(TAG, "Error in database operation", e);
                }
            }
        }
        try (Cursor cursor = db.query("sqlite_master", null, "type='index' and name like 'related_idx_pword%'", null, null, null, null)) {
            if (cursor == null || !cursor.moveToFirst()) {
                try {
                    db.execSQL("create index 'related_idx_pword' on related (pword)");
                }catch (SQLiteException e){
                    Log.e(TAG, "Error in database operation", e);
                }

            }
        }
        try (Cursor cursor = db.query("sqlite_master", null, "type='index' and name like 'related_idx_cword%'", null, null, null, null)) {
            if (cursor == null || !cursor.moveToFirst()) {
                try {
                    db.execSQL("create index 'related_idx_cword' on related (cword)");
                }catch (SQLiteException e){
                    Log.e(TAG, "Error in database operation", e);
                }

            }
        }


    }



//    public void checkPhoneticKeyboardSetting() {
//        if (checkDBConnection()) return;
//        try {
//            checkPhoneticKeyboardSettingOnDB(db);
//        } catch (Exception e) {
//            Log.e(TAG, "Error in database operation", e);
//        }
//
//
//    }


    /**
     * Checks and updates phonetic keyboard settings consistency between preferences and database.
     *
     * <p>This method ensures that the keyboard configuration stored in the database
     * matches the user's preference setting. It handles different phonetic keyboard types:
     * <ul>
     *   <li>hsu - Hsu phonetic keyboard</li>
     *   <li>eten26 - ETEN 26-key phonetic keyboard</li>
     *   <li>eten - ETEN 41-key phonetic keyboard</li>
     *   <li>standard - Standard BPMF phonetic keyboard (default)</li>
     * </ul>
     *
     * <p>If the database configuration doesn't match the preference, it updates the
     * database to match the preference setting.
     */
    public void checkPhoneticKeyboardSetting() {
        if (checkDBConnection()) return;
        String selectedPhoneticKeyboardType = mLIMEPref.getPhoneticKeyboardType();
        if (DEBUG)
            Log.i("OnUpgrade()", "checkPhoneticKeyboardSettingOnDB:" + selectedPhoneticKeyboardType);
        switch (selectedPhoneticKeyboardType) {
            case LIME.IM_PHONETIC_KEYBOARD_TYPE_HSU:
                setIMConfigKeyboard(LIME.IM_PHONETIC,
                        getKeyboardInfo( LIME.IM_PHONETIC_KEYBOARD_HSU, LIME.DB_IM_COLUMN_DESC), LIME.IM_PHONETIC_KEYBOARD_HSU);//jeremy '12,6,6 new hsu and et26 keybaord

                break;
            case LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN26:
                setIMConfigKeyboard( LIME.IM_PHONETIC,
                        getKeyboardInfo( LIME.IM_PHONETIC_KEYBOARD_ETEN26, LIME.DB_IM_COLUMN_DESC), LIME.IM_PHONETIC_KEYBOARD_ETEN26);
                break;
            case LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN:
                setIMConfigKeyboard( LIME.IM_PHONETIC,
                        getKeyboardInfo( LIME.IM_PHONETIC_KEYBOARD_ETEN, LIME.DB_IM_COLUMN_DESC), LIME.IM_PHONETIC_KEYBOARD_ETEN);
                break;
            default:
                setIMConfigKeyboard(LIME.IM_PHONETIC,
                        getKeyboardInfo( LIME.IM_PHONETIC_KEYBOARD_PHONETIC, LIME.DB_IM_COLUMN_DESC), LIME.IM_PHONETIC_KEYBOARD_PHONETIC
                );
                break;
        }
    }


    /**
     * Opens or reopens the database connection.
     * 
     * <p>This method manages the shared static database connection. If force_reload
     * is true, it closes any existing connection and opens a new one. Otherwise,
     * it returns true if a valid connection already exists.
     * 
     * <p>When reopening, this method also clears the related phrase score cache.
     * 
     * @param force_reload If true, force close and reopen the connection; if false,
     *                     return true if connection already exists
     * @return true if database connection is open and ready, false otherwise
     */
    public boolean openDBConnection(boolean force_reload) {
        if (DEBUG) {
            Log.i(TAG, "openDBConnection(), force_reload = " + force_reload);
            if (db != null)
                Log.i(TAG, "db.isOpen()" + db.isOpen());
        }

        // During an import the query below would wait until its end, also on the main thread. During a restore it would
        // open the file that is being replaced. The one who holds the database opens it again.
        if (!force_reload && databaseOnHold && Thread.currentThread() != importThread) return false;

        if (!force_reload) {
            // Another thread can put a new one in its place at any time.
            SQLiteDatabase present = db;
            if (present != null && present.isOpen()) {
                try (Cursor cursor = present.rawQuery("SELECT 1", null)) {
                    return true;
                } catch (Exception e) {
                    Log.w(TAG, "openDBConnection(): existing database handle is stale, reopening", e);
                    try {
                        present.close();
                    } catch (Exception closeError) {
                        Log.e(TAG, "Error closing stale database handle", closeError);
                    }
                }
            }
            return openIfFileStays();
        }

        try {
            // Use the helper's own close() rather than a raw db.close(): a raw close
            // leaves this SQLiteOpenHelper holding a stale handle, so a later
            // getWritableDatabase() (e.g. a restore replaces the DB
            // file) can hand back a dead connection and throw "attempt to re-open an
            // already-closed object". close() drops the cached connection so the
            // getWritableDatabase() below opens the (new) file fresh.
            close();
        } catch (Exception e) {
            Log.e(TAG, "Error in database operation", e);
        }
        db = this.getWritableDatabase();
        EMOJI_CHANGES.incrementAndGet();
        databaseOnHold = false;
        return db != null && db.isOpen();
    }

    /**
     * Opens the file only if nobody replaces it. Otherwise LIME would go on with the old file, and all that the user learns
     * later would be lost. It must not wait: the caller can have the monitor of this object, and the one who replaces the
     * file needs that for {@link #close()}.
     */
    private boolean openIfFileStays() {
        if (!FILE_LOCK.readLock().tryLock()) return false;
        try {
            if (databaseOnHold && Thread.currentThread() != importThread) return false;
            // The one who has replaced the file has opened the new one.
            if (db != null && db.isOpen()) return true;
            db = getWritableDatabase();
            EMOJI_CHANGES.incrementAndGet();
            return db != null && db.isOpen();
        } finally {
            FILE_LOCK.readLock().unlock();
        }
    }

    public void ensureCurrentDatabase() {
        if (checkDBConnection()) {
            return;
        }

        // LIME DB 105: the schema/keyboard repairs and the imkeys/imkeynames backfill moved to
        // the one-time version < 105 migration in onUpgrade() — SQLiteOpenHelper runs it only on a
        // version increase and stamps the version itself, so a 105 DB is complete and there is
        // nothing to repair on every open. Only the English dictionary remains here: it has
        // its own version row in the table im, and this costs almost nothing if it is current.
        // LIME 6 made these files. Now lime-core has both.
        for (String name : new String[]{"emoji.db", "hanconvertv2.db", "hanconvert.db"}) {
            if (mContext.getDatabasePath(name).exists()) SQLiteDatabase.deleteDatabase(mContext.getDatabasePath(name));
        }
        refreshDictionaryDataIfNeeded();
        repairPhoneticKeyboardType();
        // With the first start, lime-core brings the new related words.
        if (!FirstStart.enabled) RelatedUpdate.startIfNeeded(db, mContext, () -> org.limeime.SearchServer.resetCache(true));
    }

    @Override
    public void close() {
        RelatedUpdate.stop();
        super.close();
    }

    /**
     * Until 6.1.38, a layout with 注音 symbols could stand beside another type. A table of 注音 can still name one.
     *
     * <p>6.1.38 also stored the name that an iPhone has for the type, and read the keys as 標準. If the keyboard shows 標準 too,
     * it stays 標準, because that is how the user types. With another layout the name becomes the one of Android.
     */
    private void repairPhoneticKeyboardType() {
        try {
            List<ImConfig> rows = getImConfigList(LIME.DB_TABLE_PHONETIC, LIME.DB_KEYBOARD);
            if (rows == null || rows.isEmpty()) return;
            String layout = rows.get(0).getKeyboard();
            String stored = mLIMEPref.getParameterString("phonetic_keyboard_type", LIME.DB_TABLE_PHONETIC);
            String present = mLIMEPref.getPhoneticKeyboardType();
            boolean nameOfIphone = !present.equals(stored);
            setPhoneticKeyboardType(stored, nameOfIphone && LIME.DB_TABLE_PHONETIC.equals(layout) ? LIME.IM_PHONETIC_STANDARD
                    : PhoneticKeyboardType.repaired(present, layout));
        } catch (org.sqlite.database.SQLException e) {
            Log.e(TAG, "Cannot read the layout of the phonetic keyboard", e);
        }
    }

    private void setPhoneticKeyboardType(String present, String type) {
        if (type.equals(present)) return;
        mLIMEPref.setParameter("phonetic_keyboard_type", type);
        mLIMEPref.resetStartupConfigVersion();
    }

    /** The caller gives up then, so the log must show it. It must not show the word. */
    private boolean cannotSaveWord() {
        boolean unavailable = checkDBConnection();
        if (unavailable) Log.w(TAG, "a word or score was not saved, because the database is not available");
        return unavailable;
    }

    /**
     * Jeremy '12,5,1  checkDBConnection try to openDBConnection if db is not open.
     * Return true if the db connection is valid, return false if dbConnection is not valid
     *
     * @return return true if db connection is ready.
     */
    private boolean checkDBConnection() {
        //Jeremy '12,5,1 mapping loading. db is locked
        if (DEBUG)
            Log.i(TAG, "checkDBConnection()");

        // The text import holds the database itself and must still reach it inside its transaction.
        if (databaseOnHold && Thread.currentThread() != importThread) {   //mapping loading in progress, database is not available for query
            if (DEBUG)
                Log.i(TAG, "checkDBConnection() : mapping loading ");
            
            // Only show Toast and loop on main thread (UI thread)
            // In test environments or background threads, don't block indefinitely
            Looper mainLooper = Looper.getMainLooper();
            if (mainLooper != null && Looper.myLooper() == mainLooper) {
                // Never touch the DB from the main thread while a maintenance
                // operation holds the connection: openDBConnection()'s SELECT 1
                // probe parks in SQLiteConnectionPool until the bulk transaction
                // finishes → ANR (Android Vitals, onStartInput). Fail fast;
                // callers return empty defaults and retry on the next query.
                return true;
            } else {
                // We're on a background thread or in test environment
                // Don't block indefinitely - wait with timeout instead
                if (DEBUG)
                    Log.w(TAG, "checkDBConnection() : database on hold but not on main thread, waiting with timeout");
                
                // Wait up to 5 seconds for database to become available
                long startTime = System.currentTimeMillis();
                long timeoutMs = 5000; // 5 second timeout
                
                while (databaseOnHold && (System.currentTimeMillis() - startTime) < timeoutMs) {
                    try {
                        Thread.sleep(100); // Check every 100ms
                    } catch (InterruptedException e) {
                        Thread.currentThread().interrupt();
                        break;
                    }
                }
                
                if (databaseOnHold) {
                    Log.w(TAG, "checkDBConnection() : database still on hold after timeout, returning error");
                    return true; // Return error (database not available)
                }
                // Database became available, fall through to check connection
            }
        }
        
        // Check database connection (either databaseOnHold was false, or it became false after waiting)
        return !openDBConnection(false);


    }

    /**
     * Deletes all records from the specified tableName.
     * 
     * <p>This method:
     * <ul>
     *   <li>Waits for any active loading thread to complete</li>
     *   <li>Deletes all records from the tableName if any exist</li>
     *   <li>Resets IM information for the tableName</li>
     *   <li>Clears the blacklist cache</li>
     * </ul>
     * 
     * <p>This is typically used when reloading a mapping file or resetting
     * an input method tableName.
     * 
     * @param tableName The tableName name to clear (must be a valid tableName name)
     */
    public void clearTable(String tableName) {
        write(() -> {
            clearTableNow(tableName);
            tableDecided(tableName, true);
        });
    }

    private File databaseFile() {
        return mContext.getDatabasePath(LIME.DATABASE_NAME);
    }

    /** The user installed or removed an input method, and the change is in the file. The other devices of the user follow this. */
    private void tableDecided(String table, boolean removed) {
        if (!isValidTableName(table) || LIME.DB_TABLE_RELATED.equals(table) || !learnsWithLimeCore()) return;
        try {
            LimeLearn.decideTable(databaseFile(), table, removed);
        } catch (LimeLd.Failure e) {
            Log.e(TAG, "The decision about " + table + " was not written", e);
        }
    }

    private void learnedDataChanged() {
        if (!learnsWithLimeCore()) return;
        try {
            LimeLearn.dataChanged(databaseFile());
        } catch (LimeLd.Failure e) {
            Log.e(TAG, "lime_data_changed failed", e); // The change goes with the next full run of the sync.
        }
    }

    /**
     * The user removes an input method without its learned words: the rows, their picks and the saved copy go together, or nothing.
     *
     * @throws RuntimeException if nothing changed
     */
    public void clearWithoutLearned(String table) {
        if (!isValidTableName(table) || LIME.DB_TABLE_RELATED.equals(table)) throw new IllegalArgumentException(table);
        waitForTextImport();
        LD_SEARCH.finishWriting(); // A pick from before must not come after it.
        boolean done = write(false, () -> {
            if (checkDBConnection()) return false;
            db.beginTransaction();
            try {
                db.delete(table, null, null);
                LearnedWords.forgetLater(db, table);
                db.setTransactionSuccessful();
            } finally {
                db.endTransaction();
            }
            LearnedWords.forgetWaiting(db, databaseFile());
            return true;
        });
        if (!done) throw new IllegalStateException("The database is not available");
        clearTable(table); // the rest: the information about the table and the caches
    }

    private void clearTableNow(String tableName) {

        if (DEBUG)
            Log.i(TAG, "clearTable()");
        waitForTextImport();

        if (LIME.DB_TABLE_RELATED.equals(tableName)) run(beforePairWriteForTesting);
        if (countRecords(tableName, null, null) > 0) {
            db.beginTransaction();
            try {
                db.delete(tableName, null, null);
                if (LIME.DB_TABLE_RELATED.equals(tableName)) RelatedList.empty(db);
                db.setTransactionSuccessful();
            } finally {
                db.endTransaction();
            }
        }


        // After the table: the first start can end during the delete, and then it has read these pairs.
        if (LIME.DB_TABLE_RELATED.equals(tableName) && keepsPairsInCore()) changePair(LimePairs::clear);

        finish = false;
        resetImConfig(tableName);

        // Reset cache in SearchServer to ensure consistency
        org.limeime.SearchServer.resetCache(true);
    }


    /**
     * Counts records in a table with optional filtering.
     * 
     * <p>This is the unified method for counting records. It supports optional
     * WHERE clause filtering and uses parameterized queries for security.
     * 
     * <p>This method replaces the need for multiple count methods:
     * <ul>
     *   <li>Use with null whereClause for all records</li>
     *   <li>Use with WHERE clause for filtered records</li>
     * </ul>
     * 
     * @param table The table name to count records from
     * @param whereClause Optional WHERE clause (null for all records). Use "?" placeholders for values.
     * @param whereArgs Optional WHERE arguments for parameterized queries (null if whereClause is null)
     * @return The number of matching records, or 0 if error or empty
     */
    public int countRecords(String table, String whereClause, String[] whereArgs) {
        if (checkDBConnection()) return 0;

        try {
            // Validate table name before using in query
            if (!isValidTableName(table)) {
                Log.e(TAG, "countRecords(): Invalid table name: " + table);
                return 0;
            }

            // Verify table exists before querying
            Cursor tableCheck = db.rawQuery(
                "SELECT name FROM sqlite_master WHERE type='table' AND name=?",
                new String[]{table});
            boolean tableExists = tableCheck != null && tableCheck.getCount() > 0;
            if (tableCheck != null) {
                tableCheck.close();
            }
            if (!tableExists) {
                Log.w(TAG, "countRecords(): Table not found: " + table);
                return 0;
            }

            StringBuilder queryBuilder = new StringBuilder("SELECT COUNT(*) as count FROM ");
            queryBuilder.append(table);
            
            if (whereClause != null && !whereClause.isEmpty()) {
                queryBuilder.append(" WHERE ").append(whereClause);
            }

            Cursor cursor = db.rawQuery(queryBuilder.toString(), whereArgs);
            if (cursor == null) return 0;
            
            int total = 0;
            if (cursor.moveToFirst()) {
                total = getCursorInt(cursor, LIME.DB_TOTAL_COUNT);
            }
            cursor.close();
            
            if (DEBUG) {
                Log.i(TAG, "countRecords() Table: " + table + ", Count: " + total);
            }
            return total;
        } catch (Exception e) {
            Log.e(TAG, "countRecords(): Error in database operation", e);
        }
        return 0;
    }


    /**
     * Resets a mapping tableName by deleting all records and clearing the cache.
     * 
     * <p>This method safely deletes all records from the specified tableName and then
     * resets the SearchServer cache to ensure consistency. This is typically
     * used when reloading mapping data.
     * 
     * <p>The method performs the following operations:
     * <ul>
     *   <li>Validates the tableName name to prevent SQL injection</li>
     *   <li>Checks database connection status</li>
     *   <li>Deletes all records from the specified tableName</li>
     *   <li>Resets the SearchServer cache to ensure consistency</li>
     * </ul>
     * 
     * <p>If the tableName name is invalid or the database connection is unavailable,
     * the method will log an error and return without performing any operations.
     * 
     * @param tableName The tableName name to reset (must be valid according to {@link #isValidTableName(String)})
     * @throws IllegalArgumentException if tableName name is null or empty
     */
//    public void clearTable(String tableName) {
//        if (tableName == null || tableName.isEmpty()) {
//            Log.e(TAG, "clearTable(): Table name cannot be null or empty");
//            throw new IllegalArgumentException("Table name cannot be null or empty");
//        }
//
//        if (!isValidTableName(tableName)) {
//            Log.e(TAG, "clearTable(): Invalid tableName name: " + tableName);
//            return;
//        }
//
//        if (checkDBConnection()) {
//            Log.e(TAG, "resetMapping(): Database connection unavailable");
//            return;
//        }
//
//        if (DEBUG) {
//            Log.i(TAG, "clearTable() on " + tableName);
//        }
//
//        try {
//            clearTable(tableName);
//
//            // Reset cache in SearchServer to ensure consistency
//            org.limeime.SearchServer.resetCache(true);
//        } catch (Exception e) {
//            Log.e(TAG, "clearTable(): Error resetting mapping tableName: " + tableName, e);
//        }
//    }

    /**
     * Resets the SearchServer cache.
     * 
     * <p>This method clears the cache maintained by SearchServer to ensure
     * that subsequent queries reflect the current database state. This should
     * be called after any database modifications that affect search results.
     */
    public void resetCache() {
        org.limeime.SearchServer.resetCache(true);
    }

    /**
     * Gets the count of records loaded during the last file loading operation.
     * 
     * @return The number of records loaded, or 0 if no loading operation has occurred
     */
    public int getCountImported() {
        return count;
    }

    /**
     * Gets the progress percentage of the current file loading operation.
     * 
     * <p>This value ranges from 0 to 100, representing the percentage of the
     * file that has been processed. Useful for progress reporting during
     * mapping file imports.
     * 
     * @return Progress percentage (0-100), or 0 if no loading operation is in progress
     */
    public int getProgressPercentageDone() {
        return progressPercentageDone;
    }



    /**
     * Adds or updates a related phrase record in the database.
     * 
     * <p>This method handles user dictionary learning for related phrases:
     * <ul>
     *   <li>If the phrase doesn't exist, creates a new record with score 1</li>
     *   <li>If the phrase exists, increments the user score</li>
     *   <li>Removes Chinese symbols if learning is enabled</li>
     *   <li>Updates the total user dictionary record count</li>
     * </ul>
     * 
     * <p>The method respects the user's "learn related words" preference setting.
     * If learning is disabled and cword is not null, the method returns -1.
     * 
     * @param pword The parent word (previous word in the phrase)
     * @param cword The child word (next word in the phrase), or null for frequency tracking
     * @return The updated score after the operation, or -1 if operation was skipped
     */
    public int addOrUpdateRelatedPhraseRecord(String pword, String cword) {
        int score;
        // No pair is dropped: each try waits in SQLite for the other writer, and the lock of this object is free between two tries.
        while ((score = write(-1, () -> learnPair(pword, cword), Change.NONE)) == IS_BUSY) run(pairWriteIsBusyForTesting);
        return score;
    }

    private synchronized int learnPair(String pword, String cword) {

        //Jeremy '12,4,17 !checkDBConnection() when db is restoring or replaced.
        if (cannotSaveWord()) return -1;

        // Jeremy '11,6,12
        // Return if not learning related words and cword is not null (recording word frequency in IM relatedlist field)
        if (!mLIMEPref.getLearnRelatedWord() && cword != null) return -1;

        // Remove all the chinese symbols from the related words. lime-core has its own rule for them.
        final String typed = cword; // lime-core has its own rule for signs.
        if (mLIMEPref.getLearnRelatedWord() && !keepsPairsInCore()) {
            try {
                // Remove Punctuation
                String[] chineseSymbols = ChineseSymbol.chineseSymbols.split("\\|");
                for (String s : chineseSymbols) {
                    assert cword != null;
                    cword = cword.replaceAll(s, "");
                    if (cword.isEmpty()) {
                        return -1;
                    }
                }
            }catch(Exception e){
                Log.e(TAG, "Error in database operation", e);
            }
        }

        int dictotal = Integer.parseInt(mLIMEPref.getTotalUserdictRecords());

        if (DEBUG)
            Log.i(TAG, "addOrUpdateRelatedPhraseRecord(): pword:" + pword + " cword:" + cword + "dictotoal:" + dictotal);

        if (keepsPairsInCore()) {
            LD_SEARCH.learnPair(pword, cword);
            return usesOf(pword, cword);
        }

        int score = 1;
        boolean isNew = false, isInCore = false;

        ContentValues cv = new ContentValues();
        run(beforePairWriteForTesting);
        try {
            // An import between the search and the write could give the number of the row to another pair.
            db.beginTransaction();
            try {
                // Ask again with the write lock. The first start writes its mark with it, so while this writes `related`, it reads it later.
                isInCore = givesNextWords() && FirstStart.canSearch(db);
                Mapping munit = isInCore ? null : this.isRelatedPhraseExistOnDB(db, pword, cword);

                if (isInCore) {
                    if (DEBUG) Log.i(TAG, "addOrUpdateRelatedPhraseRecord(): the pair goes to lime-core");
                } else if (munit == null) {
                    cv.put(LIME.DB_RELATED_COLUMN_PWORD, pword);
                    cv.put(LIME.DB_RELATED_COLUMN_CWORD, cword);
                    cv.put(LIME.DB_RELATED_COLUMN_USERSCORE, score);
                    db.insert(LIME.DB_TABLE_RELATED, null, cv);
                    isNew = true;
                } else {//the item exist in preload related database.
                    score = munit.getScore() + 1;
                    cv.put(LIME.DB_RELATED_COLUMN_USERSCORE, score);
                    db.update(LIME.DB_TABLE_RELATED, cv, FIELD_ID + " = " + munit.getId(), null);

                    if (DEBUG)
                        Log.i(TAG, "addOrUpdateRelatedPhraseRecord():update score on existing record; score:" + score);
                }
                db.setTransactionSuccessful();
            } finally {
                db.endTransaction();
            }
        } catch (SQLiteDatabaseLockedException e) {
            Log.w(TAG, "A learned pair of words waits for the database", e);
            return IS_BUSY;
        } catch (Exception e) {
            Log.e(TAG, "Error in addOrUpdateRelatedPhraseRecord() database operation", e);
        }

        if (isInCore) {
            LD_SEARCH.learnPair(pword, typed);
            return usesOf(pword, typed);
        }
        if (isNew) mLIMEPref.setTotalUserdictRecords(String.valueOf(dictotal + 1));
        return score;


    }

    /**
     * Adds or updates a mapping record in the current table with default score.
     * 
     * <p>This is a convenience method that calls
     * {@link #addOrUpdateMappingRecord(String, String, String, int)} with
     * the current tablename and a score of -1 (which triggers auto-increment).
     * 
     * @param code The input code
     * @param word The output word
     */
    public void addOrUpdateMappingRecord(String code, String word) {
        addOrUpdateMappingRecord(this.tableName, code, word, -1);
    }

    /**
     * Adds or updates a mapping record in the specified table.
     * 
     * <p>This method handles user dictionary learning for code-to-word mappings:
     * <ul>
     *   <li>If the mapping doesn't exist, creates a new record</li>
     *   <li>If the mapping exists, updates the score until the first start of LIME 7 is complete. Then lime-core keeps the picks, and an
     *       existing row stays as it is</li>
     *   <li>For phonetic table, also creates/updates the no-tone code column</li>
     *   <li>Removes the code from blacklist cache if it was previously blacklisted</li>
     * </ul>
     * 
     * <p>If score is -1, the method will auto-increment the existing score
     * or set it to 1 for new records.
     * 
     * @param table The table name to update (must be valid)
     * @param code The input code to map
     * @param word The output word
     * @param score The score to set, or -1 to auto-increment existing score or set to 1 for new records
     */
    public void addOrUpdateMappingRecord(String table, String code, String word, int score) {
        write(() -> learnWord(table, code, word, score), Change.SCORES);
    }

    private synchronized void learnWord(String table, String code, String word, int score) {
        //String code = preProcessingRemappingCode(raw_code);  //Jeremy '12,6,4 the code is build from mapping.getcode() should not do remap again.
        if (DEBUG)
            Log.i(TAG, "addOrUpdateMappingRecord(), code = '" + code + "'. word=" + word + ", score =" + score);
        //Jeremy '12,4,17 !checkDBConnection() when db is restoring or replaced.
        if (cannotSaveWord()) return;

        try {
            Mapping munit = isMappingExistOnDB(db, table, code, word);
            ContentValues cv = new ContentValues();
            // The old score of a row has no effect any more, so it does not change. LearnedWords.uses is the number of its picks.
            if (munit != null && FirstStart.canSearch(db)) return;

            if (munit == null) {
                if (!code.isEmpty() && !word.isEmpty()) {

                    cv.put(FIELD_CODE, code);
                    if (table.equals(LIME.DB_TABLE_PHONETIC)) {
                        String noToneCode = code.replaceAll("[ 3467]", "");
                        cv.put(FIELD_NO_TONE_CODE, noToneCode);//Jeremy '12,6,1, add missing space
                    }
                    cv.put(FIELD_WORD, word);
                    cv.put(FIELD_SCORE, (score == -1) ? 1 : score);
                    db.insert(table, null, cv);


                    if (DEBUG)
                        Log.i(TAG, "addOrUpdateMappingRecord(): mapping does not exist, new record inserted");
                }

            } else {//the item exist in preload related database.

                int newScore = (score == -1) ? munit.getScore() + 1 : score;
                cv.put(FIELD_SCORE, newScore);
                db.update(table, cv, FIELD_ID + " = " + munit.getId(), null);
                if (DEBUG)
                    Log.i(TAG, "addOrUpdateMappingRecord(): mapping exist, update score on existing record; score:" + score);
            }
        } catch (Exception e) {
            Log.e(TAG, "Error in addOrUpdateMappingRecord() database operation", e);
        }

    }

    /**
     * Increments the score of a mapping record.
     * 
     * <p>This method increments the user score for a selected mapping:
     * <ul>
     *   <li>For related phrase records: updates the userscore in the related table</li>
     *   <li>For regular mapping records: counts the pick for each code of the word, as LIME 6 does, also for the first result and
     *       without 啟動選取排序. lime-core writes this to {@code ngram}. Until the first start of LIME 7 is complete, the score of the IM
     *       table grows, and the first start takes it</li>
     * </ul>
     * 
     * <p>The score increment helps the system learn which mappings are preferred
     * by the user, improving future suggestions.
     * 
     * @param srcUnit The Mapping object containing the record to update
     */
    public void addScore(Mapping srcUnit) {
        addScore(srcUnit, tableName);
    }

    /** The user can switch the table before this runs, so the caller names the table of the pick. */
    public void addScore(Mapping srcUnit, String table) {
        write(() -> learnPick(srcUnit, table), Change.SCORES);
    }

    private synchronized void learnPick(Mapping srcUnit, String table) {

        //Jeremy '12,4,17 !checkDBConnection() when db is restoring or replaced.
        if (cannotSaveWord()) return;

        //Jeremy '11,7,31  even selected from related list, update the corresponding score in im table.
        // Jeremy '11,6,12 Id=null denotes selection from related list in im table
        //Jeremy '11,9,8 query highest score first.  Erase related list if new score is not highest.
        try {

            if (srcUnit != null && srcUnit.getWord() != null &&
                    !srcUnit.getWord().trim().isEmpty()) {

                if (DEBUG) Log.i(TAG, "addScore(): addScore on word:" + srcUnit.getWord());

                if (srcUnit.isRelatedPhraseRecord()) {
                    // learnPair counts this commit as a use of the pair.
                    if (keepsPairsInCore()) return;
                    run(beforePairWriteForTesting);
                    // An import can have replaced the related words since the candidate was read, and then its row number
                    // belongs to another pair. So the two words decide, and the number only between equal pairs.
                    // Asked again with the write lock, as for a new pair. Then the commit is the use of the pair.
                    db.beginTransaction();
                    try {
                        if (!givesNextWords() || !FirstStart.canSearch(db)) {
                            db.execSQL("UPDATE related SET score = IFNULL(score, 0) + 1 WHERE _id = (SELECT _id FROM related"
                                    + " WHERE pword = ? AND cword = ? ORDER BY _id = ? DESC, _id LIMIT 1)",
                                    new Object[]{srcUnit.getPword(), srcUnit.getWord(), srcUnit.getId()});
                        }
                        db.setTransactionSuccessful();
                    } finally {
                        db.endTransaction();
                    }
                } else {
                    if (!isValidTableName(table)) return;
                    if (isBuilt(srcUnit)) { // It has no row. Before the first start is complete, this raises the scores of its starts.
                        List<String[]> starts = startsOf(srcUnit, table);
                        if (!starts.isEmpty()) LD_SEARCH.learnPlaces(table, starts, 0);
                        return;
                    }
                    // Jeremy 11',7,29  update according to word instead of ID, may have multiple records matching word but with diff code/id
                    // The candidate can be older than its row, so a pick must not lower the saved score.
                    if (LearnedWords.raiseScore(db, table, null, srcUnit.getWord(), srcUnit.getScore())) return;
                    // From here on, nothing writes a score for a pick.
                    if (!learnsWithLimeCore() || !hasRow(srcUnit)) return;
                    Mapping row = rowOf(srcUnit, table); // lime-core counts the pick for each code of the word, as LIME 6 on Android.
                    if (row != null && row.getCodeorig() != null) LD_SEARCH.learnWord(table, row.getCodeorig(), row.getWord(), 0);
                }
            }
        } catch (Exception e) {
            Log.e(TAG, "Error in database operation", e);
        }
    }


    /** The input table has the picked text. The search without lime-core gives the number of its row. */
    private static boolean hasRow(Mapping picked) {
        LimeLd.Found found = picked.getFound();
        if (found != null) return (found.sources & LimeLd.TABLE) != 0;
        return picked.getId() != null && (picked.isExactMatchToCodeRecord() || picked.isPartialMatchToCodeRecord());
    }

    /**
     * Neither the table nor the learning has it: lime-core joined it from words, or only the model knows it. LIME 6 built each such phrase
     * and counted its starts. SearchServer.swift has the same rule.
     */
    private static boolean isBuilt(Mapping picked) {
        LimeLd.Found found = picked.getFound();
        return found != null && (found.sources & (LimeLd.TABLE | LimeLd.LEARNED)) == 0;
    }

    /** @return the codes of the word, each with the word */
    private List<String[]> placesOf(String word, String table) {
        Set<String> codes = new LinkedHashSet<>();
        List<Mapping> rows = getMappingByWord(word, table);
        if (rows != null) for (Mapping row : rows) if (row.getCodeorig() != null && !row.getCodeorig().isEmpty()) codes.add(row.getCodeorig());
        List<String[]> places = new ArrayList<>();
        for (String code : codes) places.add(new String[]{code, word});
        return places;
    }

    /**
     * LIME 6 counts each start of a phrase that it built: the first character, the first two, and so on, but no later character alone. Only
     * this one code counts, and only if the table has the row. In 注音 it is only the first character.
     */
    private List<String[]> startsOf(Mapping picked, String table) {
        List<String[]> places = new ArrayList<>();
        LimeLd.Found found = picked.getFound();
        String[] readings = picked.getReadings();
        if ((found.flags & LimeLd.SHORT_CODE) != 0 || readings == null || !mLIMEPref.getLearnPhrase()) return places;
        String word = picked.getWord();
        if (LIME.DB_TABLE_PHONETIC.equals(table)) {
            if (found.cuts.length != readings.length || found.cuts[0] > found.code.length()) return places;
            Mapping first = new Mapping();
            first.setWord(word.substring(0, word.offsetByCodePoints(0, 1)));
            first.setCode(found.code.substring(0, found.cuts[0]));
            first.setReadings(new String[]{readings[0]});
            Mapping row = rowOf(first, table);
            if (row != null) places.add(new String[]{row.getCodeorig(), row.getWord()});
            return places;
        }
        StringBuilder code = new StringBuilder();
        for (int i = 0, end = 0; i < readings.length && !readings[i].isEmpty(); i++) {
            code.append(readings[i]);
            end = word.offsetByCodePoints(end, 1);
            for (String[] place : placesOf(word.substring(0, end), table)) if (place[0].equalsIgnoreCase(code.toString())) places.add(place);
        }
        return places;
    }

    /**
     * The row of a result of lime-core, which has no row number. Its code can lack the tones, so the row has the right one. SearchServer.swift
     * has the same for iOS.
     */
    private Mapping rowOf(Mapping picked, String table) {
        List<Mapping> rows = getMappingByWord(picked.getWord(), table);
        String typed = picked.getCode(), read = picked.getReadings() == null ? "" : String.join("", picked.getReadings());
        if (rows == null || typed == null) return null;
        boolean phonetic = LIME.DB_TABLE_PHONETIC.equals(table);
        // An empty reading: the user typed only the start of the last character, or lime-core does not know the keys of each one.
        if (picked.getReadings() != null && !Arrays.asList(picked.getReadings()).contains("")) {
            rows.removeIf(row -> !(phonetic ? row.getCode().replaceAll("[3467 ]", "") : row.getCode()).equalsIgnoreCase(read));
        }
        String keys = typed.trim(), spoken = keys.replace(" ", "");
        for (Mapping row : rows) if (row.getCode().trim().equals(keys)) return row;
        // 2 characters can have only one typed tone. The row must have it too.
        if (phonetic) for (Mapping row : rows) if (isPartOf(spoken, row.getCode())) return row;
        return rows.isEmpty() ? null : rows.get(0);
    }

    /** The text has these keys in the same order, and maybe others between them. */
    private static boolean isPartOf(String keys, String text) {
        int found = 0;
        for (int i = 0; i < text.length() && found < keys.length(); i++) if (text.charAt(i) == keys.charAt(found)) found++;
        return found == keys.length();
    }

    /**
     * Retrieves all mapping records that match a given word.
     * 
     * <p>This method performs a reverse lookup - finding all codes that map to
     * a specific word. Results are sorted by score in descending order.
     * 
     * <p>This is useful for:
     * <ul>
     *   <li>Reverse lookup features</li>
     *   <li>Finding alternative codes for a word</li>
     *   <li>Phrase learning (getting code from word)</li>
     * </ul>
     * 
     * @param keyword The word to search for (must not be null or empty)
     * @param table The table name to search in
     * @return List of Mapping objects matching the word, or null if database error
     */
    public List<Mapping> getMappingByWord(String keyword, String table) {

        if (DEBUG)
            Log.i(TAG, "getMappingByWord(): table name:" + table + "  keyword:" + keyword);

        if (checkDBConnection()) return null;

        List<Mapping> result = new LinkedList<>();

        try {

            if (keyword != null && !keyword.trim().isEmpty()) {
                Cursor cursor;
                cursor = db.query(table, columnsWithUses(table), FIELD_WORD + " = ?", new String[]{keyword}, null,
                        null, FIELD_USES + " DESC", null);
                if (DEBUG)
                    Log.i(TAG, "getMappingByWord():table name:" + table + "  keyword:"
                            + keyword + "  cursor.getCount:"
                            + cursor.getCount());

                if (cursor != null) {
                    if (cursor.moveToFirst()) {
                        do {
                            Mapping munit = new Mapping();
                            munit.setId(getCursorString(cursor,FIELD_ID));
                            munit.setCode(getCursorString(cursor, FIELD_CODE));
                            munit.setCodeorig(getCursorString(cursor, FIELD_CODE)); // getCode() makes it lower case.
                            munit.setWord(getCursorString(cursor, FIELD_WORD));
                            munit.setExactMatchToWordRecord();
                            munit.setScore(getCursorInt(cursor, FIELD_USES));
                            result.add(munit);

                        } while (cursor.moveToNext());

                    }
                    cursor.close();
                }
            }
        } catch (Exception e) {
            Log.e(TAG, "Error in getMappingByWord()", e);
        }

        if (DEBUG)
            Log.i(TAG, "getMappingByWord() Result.size() = " + result.size());


        return result;
    }
    /**
     * Performs reverse lookup to get all codes for a given keyword.
     *
     * <p>This method finds all input codes that map to the given word and
     * returns them as a formatted string with key names converted using
     * {@link #keyToKeyName(String, String, Boolean)}.
     *
     * <p>The result format is: "word=code1; code2; code3"
     *
     * <p>This method respects the reverse lookup table preference setting.
     * If reverse lookup is disabled or the table is set to "none", returns null.
     *
     * @param keyword The word to look up codes for
     * @return Formatted string of codes, or null if not found or reverse lookup disabled
     */
    public String getCodeListStringByWord(String keyword) {

        if (checkDBConnection()) return null;

        String table = mLIMEPref.getRerverseLookupTable(tableName);

        if (table.equals("none")) {
            return null;
        }

        StringBuilder result = new StringBuilder();
        try {

            if (keyword != null && !keyword.trim().isEmpty()) {
                Cursor cursor;
                cursor = db.query(table, null, FIELD_WORD + " = ?", new String[]{keyword}, null,
                        null, null, null);
                if (DEBUG)
                    Log.i(TAG, "getCodeListStringByWord():table name:" + table + "  keyword:"
                            + keyword + "  cursor.getCount:"
                            + cursor.getCount());

                if (cursor != null) {

                    if (cursor.moveToFirst()) {
                        // Use helper methods to safely get column values (validates column index >= 0)
                        String word = getCursorString(cursor, FIELD_WORD);
                        String code = getCursorString(cursor, FIELD_CODE);
                        result = new StringBuilder(word + "="
                                + keyToKeyName(code, table, false));
                        if (DEBUG)
                            Log.i(TAG, "getCodeListStringByWord():Code:" + code);


                        while (cursor.moveToNext()) {
                            result.append("; ").append(keyToKeyName(getCursorString(cursor,FIELD_CODE),
                                    table, false));
                            if (DEBUG)
                                Log.i(TAG, "getCodeListStringByWord():Code:"
                                        + getCursorString(cursor,FIELD_CODE));

                        }
                    }

                    cursor.close();
                }
            }
        } catch (Exception e) {
            Log.e(TAG, "Error in getCodeListStringByWord()", e);
        }

        if (DEBUG)
            Log.i(TAG, "getCodeListStringByWord() Result:" + result);

        return result.toString();
    }


    /**
     * Converts input codes into readable key names (composing text).
     * 
     * <p>This method maps keyboard keys to their phonetic/character representations:
     * <ul>
     *   <li>For phonetic: converts codes like "1qaz" to "ㄅㄆㄇㄈ"</li>
     *   <li>For dayi: converts codes to Chinese radicals</li>
     *   <li>For array: converts codes to array notation</li>
     * </ul>
     * 
     * <p>The conversion depends on:
     * <ul>
     *   <li>Table type (phonetic, dayi, array, etc.)</li>
     *   <li>Physical keyboard type (if physical keyboard is pressed)</li>
     *   <li>Phonetic keyboard type (for phonetic table)</li>
     *   <li>Whether composing text is being built: its keys can have two meanings</li>
     * </ul>
     * 
     * <p>If the code length exceeds COMPOSING_CODE_LENGTH_LIMIT and composingText
     * is true, returns the original code without conversion.
     * 
     * @param code The input code to convert
     * @param table The table name (determines conversion rules)
     * @param composingText If true, this is for composing text display, with the layout of the user
     * @return The converted key name string, or original code if conversion fails
     */
    public String keyToKeyName(String code, String table, Boolean composingText) {
        return keyToKeyName(code, table, composingText, null, null);
    }

    /**
     * Converts input codes using optional preloaded per-IM metadata.
     * Null metadata falls back to the legacy database lookup.
     */
    public String keyToKeyName(String code, String table, Boolean composingText,
                               String configuredImKeys, String configuredImKeynames) {
        //Jeremy '11,8,30
        if (composingText && code.length() > COMPOSING_CODE_LENGTH_LIMIT)
            return code;

        boolean phonetic = LIME.DB_TABLE_PHONETIC.equals(table);
        String layout = composingText && phonetic ? mLIMEPref.getPhoneticKeyboardType() : LIME.DB_TABLE_PHONETIC;
        String reading = lastReading;
        if (composingText && phonetic && reading != null && code.equals(lastCode)) {
            code = reading;
            layout = LIME.DB_TABLE_PHONETIC;
        }
        String keyTable = phonetic ? table + layout : table;
        if (keysDefMap.get(keyTable) == null) {
            //Jeremy 11,6,4 Load keys and keynames from im table.
            String keyString = configuredImKeys != null ? configuredImKeys : getImConfig(table, "imkeys");
            String keynameString = configuredImKeynames != null ? configuredImKeynames : getImConfig(table, "imkeynames");
            String finalKeynameString = null;
            if (phonetic) {
                switch (twoMeaningsOf(layout)) {
                    case LimeLd.KEYS_ETEN26:
                        keyString = ETEN26_KEY;
                        keynameString = ETEN26_CHAR_INITIAL;
                        finalKeynameString = ETEN26_CHAR_FINAL;
                        break;
                    case LimeLd.KEYS_HSU:
                        keyString = HSU_KEY;
                        keynameString = HSU_CHAR_INITIAL;
                        finalKeynameString = HSU_CHAR_FINAL;
                        break;
                    default:
                        boolean eten = layout.equals(LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN);
                        keyString = eten ? ETEN_KEY : BPMF_KEY;
                        keynameString = eten ? ETEN_CHAR : BPMF_CHAR;
                }
            } else if (table.equals(LIME.DB_TABLE_DAYI)) {
                keyString = DAYI_KEY;
                keynameString = DAYI_CHAR;
            } else if (table.equals(LIME.DB_TABLE_ARRAY)) {
                keyString = ARRAY_KEY;
                keynameString = ARRAY_CHAR;
            } else if (keyString.isEmpty() || keynameString.isEmpty()) {
                switch (table) {
                    case LIME.DB_TABLE_CJ:
                    case LIME.DB_TABLE_CJ4:
                    case LIME.DB_TABLE_SCJ:
                    case LIME.DB_TABLE_CJ5:
                    case LIME.DB_TABLE_ECJ:
                        keyString = CJ_KEY;
                        keynameString = CJ_CHAR;
                }
            }
            if (!keyString.isEmpty()) {
                // The final map comes first: another thread that finds the other one needs both.
                if (finalKeynameString != null) keysDefMap.put("final_" + keyTable, keyNames(keyString, finalKeynameString));
                keysDefMap.put(keyTable, keyNames(keyString, keynameString));
            }
        }

        // Starting doing key to keyname conversion ------------------------------------
        if (keysDefMap.get(keyTable) == null
                || Objects.requireNonNull(keysDefMap.get(keyTable)).isEmpty()) {
            if (DEBUG)
                Log.i(TAG, "keyToKeyName():nokeysDefMap found!!");
            return code;

        } else {
            StringBuilder result = new StringBuilder();
            HashMap<String, String> keyMap = keysDefMap.get(keyTable);
            HashMap<String, String> finalKeyMap = keysDefMap.get("final_" + keyTable);
            // do the real conversion

            if (finalKeyMap == null) {
                for (int i = 0; i < code.length(); i++) {
                    assert keyMap != null;
                    String c = keyMap.get(code.substring(i, i + 1));
                    if (c != null) result.append(c);
                }
            } else {

                if (code.length() == 1) {

                    String c = "";
                    if (layout.startsWith(LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN26) &&
                            (code.equals("q") || code.equals("w")
                                    || code.equals("d") || code.equals("f")
                                    || code.equals("j") || code.equals("k"))) {
                        // Dual mapped INITIALS have words mapped for ��and �� for ETEN26
                        assert keyMap != null;
                        c = keyMap.get(code);
                    } else if (layout.startsWith(LIME.IM_PHONETIC_KEYBOARD_HSU)) //Jeremy '12,5,31 process hsu with dual code mapping only.
                    {
                        assert keyMap != null;
                        c = keyMap.get(code);
                    }
                    //}else{
                    //	c = finalKeyMap.get(code);
                    //}
                    if (c != null) result = new StringBuilder(c.trim());
                } else {
                    for (int i = 0; i < code.length(); i++) {
                        String c;
                        if (i > 0) {
                            //Jeremy '12,6,3 If the last character is a tone symbol, the preceding will be intial
                            if (phonetic
                                    && i > 1
                                    && code.substring(0, i).matches(".+[sdfj ]$")
                                    && layout.startsWith(LIME.IM_PHONETIC_KEYBOARD_HSU)) {
                                if (DEBUG)
                                    Log.i(TAG, "preProcessingRemappingCode() hsu finalremap, subcode = " + code.substring(0, i));
                                c = keyMap.get(code.substring(i, i + 1));
                            } else if (phonetic
                                    && i > 1
                                    && code.substring(0, i).matches(".+[dfjk ]$")
                                    && layout.startsWith(LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN26)) {
                                if (DEBUG)
                                    Log.i(TAG, "preProcessingRemappingCode() hsu finalremap, subcode = " + code.substring(0, i));
                                c = keyMap.get(code.substring(i, i + 1));
                            } else
                                c = finalKeyMap.get(code.substring(i, i + 1));
                        } else {
                            assert keyMap != null;
                            c = keyMap.get(code.substring(i, i + 1));
                        }
                        if (c != null) result.append(c.trim());
                    }

                }
            }
            if (DEBUG)
                Log.i(TAG, "keyToKeyName():returning:" + result);

            if (result.toString().isEmpty()) {
                return code;
            } else {
                return result.toString();
            }
        }


    }

    private static HashMap<String, String> keyNames(String keys, String names) {
        HashMap<String, String> map = new HashMap<>();
        String[] list = names.split("\\|");
        for (int i = 0; i < Math.min(keys.length(), list.length); i++) map.put(keys.substring(i, i + 1), list[i]);
        return map;
    }

    /** The keys of 許氏 and 倚天 26 have two or three meanings. The search decides which one. */
    public static boolean hasTwoMeanings(String table, LIMEPreferenceManager settings) {
        return LIME.DB_TABLE_PHONETIC.equals(table) && twoMeaningsOf(settings.getPhoneticKeyboardType()) != 0;
    }

    private static int twoMeaningsOf(String layout) {
        if (layout.startsWith(LIME.IM_PHONETIC_KEYBOARD_HSU)) return LimeLd.KEYS_HSU;
        return layout.startsWith(LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN26) ? LimeLd.KEYS_ETEN26 : 0;
    }

    

    /**
     * Preprocesses and remaps input codes based on keyboard type.
     * 
     * <p>The standard keys of the typed ones: of 倚天, 倚天 26 and 許氏, and of the soft keys with Shift.
     *
     * <p>For phonetic keyboards whose keys have two meanings (ETEN26, HSU), this method
     * handles initial/final remapping where the first character uses initial mapping
     * and subsequent characters use final mapping.
     * 
     * @param code The original input code
     * @return The remapped code, or empty string if code is null
     */
    public String preProcessingRemappingCode(String code) {
        if (DEBUG)
            Log.i(TAG, "preProcessingRemappingCode(): tableName = " + tableName + " , code=" + code);
        if (code != null) {
            String phoneticKeyboardType = mLIMEPref.getPhoneticKeyboardType();
            String keyString = "", keyRemapString = "", finalKeyRemapString = null;
            StringBuilder newcode = new StringBuilder(code);
            boolean phonetic = tableName.equals(LIME.DB_TABLE_PHONETIC);
            String remaptable = tableName + (phonetic ? phoneticKeyboardType : "") + (isPhysicalKeyboardPressed ? "|physical" : "");

            // Build cached hashmap remapping table if it's not exist
            if (keysReMap.get(remaptable) == null) {
                if (phonetic && phoneticKeyboardType.startsWith(LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN26)) {
                    keyString = ETEN26_KEY;
                    keyRemapString = ETEN26_KEY_REMAP_INITIAL;
                    finalKeyRemapString = ETEN26_KEY_REMAP_FINAL;
                } else if (phonetic && phoneticKeyboardType.startsWith(LIME.IM_PHONETIC_KEYBOARD_HSU)) {
                    keyString = HSU_KEY;
                    keyRemapString = HSU_KEY_REMAP_INITIAL;
                    finalKeyRemapString = HSU_KEY_REMAP_FINAL;
                } else if (phonetic && phoneticKeyboardType.equals(LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN)) {
                    keyString = ETEN_KEY;
                    keyRemapString = ETEN_KEY_REMAP;
                } else if (!isPhysicalKeyboardPressed) {
                    if (phonetic || tableName.equals(LIME.DB_TABLE_DAYI) || tableName.equals(LIME.DB_TABLE_EZ)) {
                        keyString = SHIFTED_NUMBERIC_KEY + SHIFTED_SYMBOL_KEY;
                        keyRemapString = SHIFTED_NUMBERIC_KEY_REMAP + SHIFTED_SYMBOL_KEY_REMAP;
                    } else if (tableName.equals(LIME.DB_TABLE_ARRAY)) {
                        keyString = SHIFTED_SYMBOL_KEY;
                        keyRemapString = SHIFTED_SYMBOL_KEY_REMAP;
                    }
                }
                if (!keyString.isEmpty()) {
                    HashMap<String, String> reMap = new HashMap<>();
                    HashMap<String, String> finalReMap = null;
                    if (finalKeyRemapString != null)
                        finalReMap = new HashMap<>();

                    for (int i = 0; i < keyString.length(); i++) {
                        reMap.put(keyString.substring(i, i + 1), keyRemapString.substring(i, i + 1));
                        if (finalReMap != null)
                            finalReMap.put(keyString.substring(i, i + 1), finalKeyRemapString.substring(i, i + 1));
                    }
                    if (finalReMap != null)
                        keysReMap.put("final_" + remaptable, finalReMap);
                    keysReMap.put(remaptable, reMap);
                }
            }

            if (keysReMap.get(remaptable) != null
                    && !Objects.requireNonNull(keysReMap.get(remaptable)).isEmpty()) {
                HashMap<String, String> reMap = keysReMap.get(remaptable);
                HashMap<String, String> finalReMap = keysReMap.get("final_" + remaptable);

                newcode = new StringBuilder();
                String c;

                if (finalReMap == null) {
                    for (int i = 0; i < code.length(); i++) {
                        String s = code.substring(i, i + 1);
                        assert reMap != null;
                        c = reMap.get(s);
                        newcode.append(Objects.requireNonNullElse(c, s));
                    }

                } else {

                    if (code.length() == 1) {
                        if (phoneticKeyboardType.startsWith(LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN26) &&
                                (code.equals("q") || code.equals("w")
                                        || code.equals("d") || code.equals("f")
                                        || code.equals("j") || code.equals("k"))) {
                            assert reMap != null;
                            c = reMap.get(code);
                        } else if (phoneticKeyboardType.startsWith(LIME.IM_PHONETIC_KEYBOARD_HSU) &&
                                (code.equals("a") || code.equals("e") ||
                                        code.equals("s") || code.equals("d") || code.equals("f") || code.equals("j"))) {
                            assert reMap != null;
                            c = reMap.get(code);
                        } else {
                            c = finalReMap.get(code);
                        }
                        newcode = new StringBuilder(Objects.requireNonNullElse(c, code));

                    } else {
                        for (int i = 0; i < code.length(); i++) {
                            String s = code.substring(i, i + 1);
                            if (i > 0) {
                                //Jeremy '12,6,3 If the last character is a tone symbol, the preceding will be intial
                                if (tableName.equals(LIME.DB_TABLE_PHONETIC)
                                        && i > 1
                                        && code.substring(0, i).matches(".+[sdfj ]$")
                                        && phoneticKeyboardType.startsWith(LIME.IM_PHONETIC_KEYBOARD_HSU)) {
                                    if (DEBUG)
                                        Log.i(TAG, "preProcessingRemappingCode() hsu finalremap, subcode = " + code.substring(0, i));
                                    c = reMap.get(s);
                                } else if (tableName.equals(LIME.DB_TABLE_PHONETIC)
                                        && i > 1
                                        && code.substring(0, i).matches(".+[dfjk ]$")
                                        && phoneticKeyboardType.startsWith(LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN26)) {
                                    if (DEBUG)
                                        Log.i(TAG, "preProcessingRemappingCode() hsu finalremap, subcode = " + code.substring(0, i));
                                    c = reMap.get(s);
                                } else
                                    c = finalReMap.get(s);
                            } else {
                                assert reMap != null;
                                c = reMap.get(s);
                            }

                            newcode.append(Objects.requireNonNullElse(c, s));
                        }
                    }
                }
            }
            if (DEBUG)
                Log.i(TAG, "preProcessingRemappingCode():newcode=" + newcode);
            return newcode.toString();
        } else
            return "";
    }

    /**
     * Jeremy '12,6,3 Build unique cache key for black list cache.
     */

    /*
     * @return Cursor for
     *
    public Cursor getDictionaryAll() {
    //Jeremy '12,5,1 !checkDBConnection() when db is restoring or replaced.
    if (!checkDBConnection()) return null;

    Cursor cursor;
    cursor = db.query("dictionary", null, null, null, null, null, null, null);
    return cursor;
    } */

    /**
     * Gets related phrase suggestions for a parent word.
     * 
     * <p>This method retrieves related phrase candidates that can follow the
     * given parent word. It respects the "similar enable" preference setting.
     * 
     * <p>If pword length > 1, it searches for phrases matching both the full
     * word and the last character, sorted by word length (longer first).
     * A word that follows both is listed once, in its first place. That is the pair of the full word.
     * 
     * <p>Results are sorted by userscore and basescore descending, and limited
     * based on the getAllRecords parameter.
     * 
     * @param pword The parent word to get related phrases for
     * @param getAllRecords If true, returns up to FINAL_RESULT_LIMIT; if false, returns up to INITIAL_RESULT_LIMIT
     * @return List of Mapping objects containing related phrase suggestions, or empty list if disabled or error
     */
    public List<Mapping> getRelatedPhrase(String pword, boolean getAllRecords) {
        if (DEBUG)
            Log.i(TAG, "getRelatedPhrase(), " + getAllRecords);

        List<Mapping> result = new LinkedList<>();


        if (mLIMEPref.getSimiliarEnable()) {

            if (pword != null && !pword.trim().isEmpty()) {

                Cursor cursor;

                // Jeremy '11,8.23 remove group by condition to avoid sorting ordr
                // Jeremy '11,8,1 add group by cword to remove duplicate items.
                //Jeremy '11,6,12, Add constraint on cword is not null (cword =null is for recoding im related list selected count).
                //Jeremy '12,12,21 Add limitClause to limit candidates in only 1 page first.
                //					to do 2 stage query.
                //Jeremy '14,12,38 Add query on word length > 1 to include last character into query
                // The limit counts different words, so it is not in the query.
                int limit = Integer.parseInt(getAllRecords ? FINAL_RESULT_LIMIT : INITIAL_RESULT_LIMIT);

                int pwordCodePointLength = pword.codePointCount(0, pword.length());
                if (pwordCodePointLength > 1) {

                    String last = codePointSubstring(pword, pwordCodePointLength - 1, pwordCodePointLength);

                    String selectString =
                            "SELECT " + FIELD_ID + ", " + FIELD_DIC_pword + ", " + FIELD_DIC_cword + ", "
                                    + LIME.DB_RELATED_COLUMN_BASESCORE + ", " + LIME.DB_RELATED_COLUMN_USERSCORE
                                    + ", length(" + FIELD_DIC_pword + ") as len FROM " + LIME.DB_TABLE_RELATED + " where ("
                                    + FIELD_DIC_pword + " = ? or " + FIELD_DIC_pword + " = ?)"
                                    + " and " + FIELD_DIC_cword + " is not null"
                                    + " order by len desc, " + LIME.DB_RELATED_COLUMN_USERSCORE + " desc, "
                                    + LIME.DB_RELATED_COLUMN_BASESCORE + " desc ";

                    if (DEBUG)
                        Log.i(TAG, "getRelatedPhrase() selectString = " + selectString);

                    try {
                        cursor = db.rawQuery(selectString, new String[]{pword, last});
                    }catch(SQLiteException sqe){
                        if (DEBUG)
                            Log.e(TAG, "Error in database operation", sqe);

                        cursor = null;
                    }


                } else {
                    cursor = db.query(LIME.DB_TABLE_RELATED, null,
                            FIELD_DIC_pword + " = ? and " + FIELD_DIC_cword + " is not null ",
                            new String[]{pword}, null, null, LIME.DB_RELATED_COLUMN_USERSCORE + " DESC, "
                            + LIME.DB_RELATED_COLUMN_BASESCORE + " DESC");
                }
                if (cursor != null) {

                    if (cursor.moveToFirst()) {

                        Set<String> words = new HashSet<>();
                        do {
                            String word = getCursorString(cursor, LIME.DB_RELATED_COLUMN_CWORD);
                            if (word == null || word.isEmpty() || !words.add(word)) continue;
                            Mapping munit = new Mapping();

                            munit.setId(getCursorString(cursor, LIME.DB_RELATED_COLUMN_ID));
                            munit.setPword(getCursorString(cursor, LIME.DB_RELATED_COLUMN_PWORD));
                            munit.setWord(word);
                            munit.setScore(getCursorInt(cursor, LIME.DB_RELATED_COLUMN_USERSCORE));
                            munit.setBasescore(getCursorInt(cursor, LIME.DB_RELATED_COLUMN_BASESCORE));
                            munit.setCode("");  munit.setRelatedPhraseRecord();
                            result.add(munit);
                        } while (words.size() < limit && cursor.moveToNext());
                        Mapping temp = new Mapping();
                        temp.setCode("has_more_records");
                        temp.setWord("...");
                        temp.setHasMoreRecordsMarkRecord();

                        if (!getAllRecords && words.size() == limit)
                            result.add(temp);
                    }
                    cursor.close();
                }
            }
        }
        return result;
    }

    /**
     * Prepares a backup of database tables to a target database file.
     * 
     * <p>This is the unified method for preparing backups. It can backup:
     * <ul>
     *   <li>One or more mapping tables (with IM information)</li>
     *   <li>Related phrase table (optional)</li>
     * </ul>
     * 
     * <p>The database connection is held during the operation to prevent concurrent access.
     * 
     * @param targetFile The target database file to write backup to
     * @param tableNames List of table names to backup (null or empty for none)
     * @param includeRelated If true, also backup the related phrase table
     * @return true if the file has all rows. It waits if the database is being replaced.
     */
    public boolean prepareBackup(File targetFile, List<String> tableNames, boolean includeRelated) {
        return write(false, () -> copyInto(targetFile, tableNames, includeRelated));
    }

    private boolean copyInto(File targetFile, List<String> tableNames, boolean includeRelated) {
        if (checkDBConnection()) return false;
        if (targetFile == null) {
            Log.e(TAG, "prepareBackup(): targetFile is null");
            return false;
        }

        // Validate all table names
        if (tableNames != null) {
            for (String tableName : tableNames) {
                if (!isValidTableName(tableName)) {
                    Log.e(TAG, "prepareBackup(): Invalid table name: " + tableName);
                    return false;
                }
            }
        }

        // Ensure parent directory exists before attaching database
        File parentDir = targetFile.getParentFile();
        if (parentDir != null && !parentDir.exists()) {
            if (!parentDir.mkdirs()) {
                Log.e(TAG, "prepareBackup(): Failed to create parent directory: " + parentDir.getAbsolutePath());
                return false;
            }
        }

        List<LimePairs.Pair> pairs = includeRelated && keepsPairsInCore() ? pairsOfUser() : null;
        holdDBConnection();
        try {
            db.execSQL("attach database '" + targetFile.getAbsolutePath() + "' as sourceDB");

            // Backup mapping tables
            if (tableNames != null && !tableNames.isEmpty()) {
                for (String tableName : tableNames) {
                    // Copy table data to sourceDB.custom (backup format)
                    copyRowsToAttachedTarget(tableName, LIME.DB_TABLE_CUSTOM, "");
                }
                
                // Copy IM information for all tables
                if (tableNames.size() == 1) {
                    // Single table: copy specific IM info
                    String tableName = tableNames.get(0);
                    copyRowsToAttachedTarget(LIME.DB_TABLE_IM, LIME.DB_TABLE_IM, " WHERE " + LIME.DB_IM_COLUMN_CODE + "='" + tableName + "'");
                    db.execSQL("update sourceDB." + LIME.DB_TABLE_IM + " set " + LIME.DB_IM_COLUMN_CODE + "='" + tableName + "'");
                } else {
                    // Multiple tables: copy all IM info for these tables
                    StringBuilder whereClause = new StringBuilder(LIME.DB_IM_COLUMN_CODE + " IN (");
                    for (int i = 0; i < tableNames.size(); i++) {
                        if (i > 0) whereClause.append(",");
                        whereClause.append("'").append(tableNames.get(i)).append("'");
                    }
                    whereClause.append(")");
                    copyRowsToAttachedTarget(LIME.DB_TABLE_IM, LIME.DB_TABLE_IM, " WHERE " + whereClause);
                }
            }

            // Backup related table if requested
            if (includeRelated) {
                if (pairs == null) {
                    copyRowsToAttachedTarget(LIME.DB_TABLE_RELATED, LIME.DB_TABLE_RELATED, "");
                    RelatedList.copyToSource(db);
                } else {
                    copyPairsToAttachedTarget(pairs);
                }
            }

            db.execSQL("detach database sourceDB");
            return true;
        } catch (Exception e) {
            Log.e(TAG, "prepareBackup(): Error during backup", e);
            try {
                db.execSQL("detach database sourceDB");
            } catch (Exception e2) {
                // Ignore detach errors
            }
            return false;
        } finally {
            unHoldDBConnection();
        }
    }

    /**
     * Prepares a backup of the related phrase database.
     * 
     * <p>This method attaches the source database file and copies all related
     * phrase records into it. The database connection is held during the operation.
     * 
     * @param sourcedbfile The path to the backup database file
     * <p>This is a convenience wrapper for {@link #prepareBackup(File, List, boolean)}
     * with includeRelated=true.
     */
    public void prepareBackupRelatedDb(String sourcedbfile) {
        prepareBackup(new File(sourcedbfile), null, true);
    }

    /**
     * Prepares a backup of a mapping table database.
     * 
     * <p>This method attaches the source database file and copies:
     * <ul>
     *   <li>All records from the specified table</li>
     *   <li>IM information for the table</li>
     * </ul>
     * 
     * <p>The database connection is held during the operation.
     * 
     * @param sourcedbfile The path to the backup database file
     * @param sourcetable The table name to backup
     * <p>This is a convenience wrapper for {@link #prepareBackup(File, List, boolean)}
     * with includeRelated=false.
     */
    public void prepareBackupDb(String sourcedbfile, String sourcetable) {
        List<String> tableNames = new ArrayList<>();
        tableNames.add(sourcetable);
        prepareBackup(new File(sourcedbfile), tableNames, false);
    }

    /**
     * Copies rows into the attached export file by the names of the columns. Their order is not the same
     * in every database: a restored iOS backup has the two scores of {@code related} the other way round.
     */
    private void copyRowsToAttachedTarget(String source, String target, String where) {
        Set<String> columns = LimeDatabaseFile.columns(db, "sourceDB", target);
        columns.retainAll(LimeDatabaseFile.columns(db, source));
        columns.remove(FIELD_ID);
        List<String> names = new ArrayList<>(columns), values = new ArrayList<>(columns);
        // Another phone has only this file, so the picks of the user go into the score.
        if (target.equals(LIME.DB_TABLE_CUSTOM)) values.replaceAll(name -> name.equals(LIME.DB_COLUMN_SCORE) ? LearnedWords.usesToKeep(db, source) : name);
        db.execSQL("insert into sourceDB." + target + " (" + joinSqlList(names) + ") select " + joinSqlList(values) + " from main." + source + where);
    }

    /** The file has the form of LIME 6, so each version of LIME can import it. */
    private void copyPairsToAttachedTarget(List<LimePairs.Pair> pairs) {
        db.beginTransaction();
        try (SQLiteStatement insert = db.compileStatement("INSERT INTO sourceDB.related(pword,cword,score,basescore) VALUES(?,?,?,0)")) {
            for (LimePairs.Pair pair : pairs) {
                insert.bindString(1, pair.first);
                insert.bindString(2, pair.second);
                insert.bindLong(3, pair.uses);
                insert.executeInsert();
            }
            db.setTransactionSuccessful();
        } finally {
            db.endTransaction();
        }
    }

    /**
     * Imports database tables from a backup database file.
     * 
     * <p>This is the unified method for importing database backups. It can import:
     * <ul>
     *   <li>One or more mapping tables (from sourceDB.custom for backup format, or sourceDB.{tableName} for direct format)</li>
     *   <li>Related phrase table (optional)</li>
     * </ul>
     * 
     * <p>The method first tries to import from sourceDB.custom (backup format), then falls back
     * to sourceDB.{tableName} (direct format) if custom table doesn't exist.
     * 
     * <p>The database connection is held during the operation to prevent concurrent access.
     * 
     * @param sourceFile The backup database file to import from
     * @param tableNames List of table names to import (null or empty for none)
     * @param includeRelated If true, also import the related phrase table. Pairs that the user learned or
     *                       added always stay.
     * @param overwriteExisting If true, the new data replaces the existing data
     * @throws LimeFileException if nothing was imported. The existing data is then unchanged.
     */
    public void importDb(File sourceFile, List<String> tableNames, boolean includeRelated, boolean overwriteExisting) {
        importDb(sourceFile, tableNames, includeRelated, overwriteExisting, !overwriteExisting, false);
    }

    /**
     * Replaces one mapping table by the table of a database file.
     *
     * @param keepLearned If true, the words that the user learned are in the new table too, also those that
     *                    were saved when the table was removed. If they cannot be kept, nothing is imported.
     * @throws LimeFileException if nothing was imported. The existing data is then unchanged.
     */
    public void importTable(File sourceFile, String tableName, boolean keepLearned) {
        importDb(sourceFile, Collections.singletonList(tableName), false, true, false, keepLearned);
    }

    /** The installed table is an older one of LIME, and the download list has a new one: a number of {@link SharedTables}. */
    public int updateOf(String table) {
        Integer update = readNow((db, signal) -> SharedTables.updateOf(db, table));
        return update == null ? SharedTables.NONE : update;
    }

    private void importDb(File sourceFile, List<String> tableNames, boolean includeRelated,
                          boolean overwriteExisting, boolean keepUnusedRelated, boolean keepLearned) {
        // Validate table names and filter out invalid ones
        List<String> validTableNames = new ArrayList<>();
        if (tableNames != null) {
            for (String tableName : tableNames) {
                if (isValidTableName(tableName)) {
                    validTableNames.add(tableName);
                } else {
                    Log.w(TAG, "importDb(): Skipping invalid table name: " + tableName);
                }
            }
        }
        if (validTableNames.isEmpty() && !includeRelated) {
            throw new LimeFileException(R.string.error_import_db, "no valid table to import");
        }

        // Nothing is deleted before the file is known to be good. See LimeDatabaseFile for the reason
        // why this must happen before ATTACH.
        LimeDatabaseFile.checkImport(sourceFile, validTableNames, includeRelated);
        if (checkDBConnection()) {
            throw new LimeFileException(R.string.error_import_db, "the database is not available");
        }
        waitForTextImport();
        boolean forget = overwriteExisting && !keepLearned;
        if (forget) LD_SEARCH.finishWriting(); // A pick from before must not count for the new table.

        List<LimePairs.Pair> back = new ArrayList<>();
        List<LimePairs.Pair> removed = includeRelated ? removedPairs() : back;
        holdDBConnection();
        boolean attached = false;
        try {
            db.execSQL("attach database ? as sourceDB", new Object[]{sourceFile.getAbsolutePath()});
            attached = true;
            // The old rows go and the new rows come together, or nothing changes.
            db.beginTransaction();
            try {
                List<SharedTables.Kept> ofUser = new ArrayList<>();
                for (String tableName : validTableNames) {
                    boolean hasCustom = !LimeDatabaseFile.columns(db, "sourceDB", LIME.DB_TABLE_CUSTOM).isEmpty();
                    String source = hasCustom ? LIME.DB_TABLE_CUSTOM : tableName;
                    SharedTables.Kept kept = overwriteExisting ? SharedTables.Kept.of(db, tableName, source, keepLearned) : null;
                    if (keepLearned) LearnedWords.save(db, tableName);
                    if (overwriteExisting) {
                        db.delete(tableName, null, null);
                        db.delete(LIME.DB_TABLE_IM, LIME.DB_IM_COLUMN_CODE + "=?", new String[]{tableName});
                    }
                    if (forget || overwriteExisting && LearnedWords.waits(db, tableName)) LearnedWords.forget(db, tableName);
                    importMappingRowsFromAttachedSource(db, tableName, source);
                    InputTables.copy(db, tableName);
                    if (keepLearned) LearnedWords.putBack(db, tableName);
                    if (kept != null) {
                        kept.putRowsBack(db);
                        ofUser.add(kept);
                    }
                }
                if (!validTableNames.isEmpty()) {
                    importImRowsFromAttachedSource(validTableNames);
                }
                for (SharedTables.Kept kept : ofUser) kept.putSettingsBack(db);
                if (validTableNames.contains(LIME.DB_TABLE_PHONETIC)) fitPhoneticLayoutToType();
                if (includeRelated) {
                    keepIfInTable(removed, back, "sourceDB.related");
                    RelatedImport.run(db, mContext, keepUnusedRelated);
                    RelatedList.takeFromSource(db);
                }
                FirstStart.runAgain(db);
                db.setTransactionSuccessful();
            } finally {
                db.endTransaction();
            }
        } catch (IOException | RuntimeException e) {
            throw new LimeFileException(R.string.error_import_db, "the import failed", e);
        } finally {
            if (attached) {
                try {
                    db.execSQL("detach database sourceDB");
                } catch (RuntimeException e) {
                    Log.e(TAG, "importDb(): Error detaching the source", e);
                }
            }
            unHoldDBConnection();
        }
        allow(back);
        createCodeIndexes(validTableNames);
        if (overwriteExisting) {
            if (forget && !validTableNames.isEmpty()) learnedDataChanged();
            for (String tableName : validTableNames) tableDecided(tableName, false);
        }

        if (validTableNames.contains(LIME.DB_TABLE_PHONETIC)) {
            repairPhoneticKeyboardType(); // The file can name the layout of 倚天 or 許氏.
            mLIMEPref.resetStartupConfigVersion();
        }
        org.limeime.SearchServer.resetCache(true);
    }

    /**
     * Creates the index for a search by code if the table has none. The order of the candidates does not depend on it:
     * every search ends its order with _id. The tables have indexes with different names, so this looks at the columns.
     */
    private static void ensureCodeIndex(SQLiteDatabase database, String table) {
        if (LIME.DB_TABLE_RELATED.equals(table)) return;
        try (Cursor indexes = database.rawQuery("PRAGMA main.index_list(\"" + table + "\")", null)) {
            while (indexes.moveToNext()) {
                String index = indexes.getString(indexes.getColumnIndexOrThrow("name"));
                try (Cursor columns = database.rawQuery("PRAGMA main.index_info(\"" + index + "\")", null)) {
                    if (columns.moveToFirst() && FIELD_CODE.equals(columns.getString(columns.getColumnIndexOrThrow("name")))) return;
                }
            }
        }
        database.execSQL("CREATE INDEX IF NOT EXISTS main.\"" + table + "_idx_code\" ON \"" + table + "\" (" + FIELD_CODE + ")");
    }

    /**
     * For databases that exist already: the shipped one has these tables without an index, so every search read all
     * their rows. It writes, so the keyboard must not call it when it opens.
     */
    public void createMissingCodeIndexes() {
        if (checkDBConnection()) return;
        createCodeIndexes(Arrays.asList(LIME.DB_TABLE_CJ5, LIME.DB_TABLE_ECJ, LIME.DB_TABLE_WB));
    }

    /**
     * An import calls this after its rows are saved, never in its transaction: if the storage has no room for the index,
     * SQLite takes back the whole transaction. A search works without the index too, so an error is only logged.
     * No row and no order changes, so the search of lime-core keeps what it knows.
     */
    private void createCodeIndexes(List<String> tables) {
        for (String table : tables) {
            Runnable create = () -> {
                try {
                    ensureCodeIndex(db, table);
                } catch (RuntimeException e) {
                    Log.e(TAG, "Creating the index of " + table + " failed", e);
                }
            };
            // All who close the file wait for the end of a text import. It must not wait for them.
            if (Thread.currentThread() == importThread) create.run();
            else write(create, Change.NONE);
        }
    }

    /**
     * Every released table of 注音 names the layout of 標準. The keys must show what the type of the user reads.
     * Another layout in the file is there on purpose and stays. Uses db itself, because the import holds it.
     */
    private void fitPhoneticLayoutToType() {
        String layout = null;
        String where = " where code=? and title=?";
        String[] row = {LIME.DB_TABLE_PHONETIC, LIME.DB_KEYBOARD};
        try (Cursor cursor = db.rawQuery("select keyboard from " + LIME.DB_TABLE_IM + where, row)) {
            if (cursor.moveToFirst()) layout = cursor.getString(0);
        }
        String fitting = resolvePhoneticKeyboardCode();
        boolean named = layout != null && !layout.isEmpty() && !layout.equals(LIME.DB_TABLE_PHONETIC);
        if (named || fitting.equals(layout)) return;
        db.execSQL("delete from " + LIME.DB_TABLE_IM + where, row);
        db.execSQL("insert into " + LIME.DB_TABLE_IM + " (code, title, desc, keyboard) values (?, ?, ifnull((select desc from main."
                + LIME.DB_TABLE_KEYBOARD + " where code=?), ?), ?)", new Object[]{row[0], row[1], fitting, fitting, fitting});
    }

    /**
     * After the restore of an iPhone backup. LIME 6.1.38 on the iPhone saved the type that the user had picked with an older
     * layout, mostly the one of 標準. Another layout stays.
     */
    public void fitRestoredPhoneticLayout() {
        if (checkDBConnection()) return;
        try {
            List<ImConfig> rows = getImConfigList(LIME.DB_TABLE_PHONETIC, LIME.DB_KEYBOARD);
            if (rows == null || rows.isEmpty() || !LIME.DB_TABLE_PHONETIC.equals(rows.get(0).getKeyboard())) return;
            db.beginTransaction();
            try {
                fitPhoneticLayoutToType();
                db.setTransactionSuccessful();
            } finally {
                db.endTransaction();
            }
            mLIMEPref.resetStartupConfigVersion();
        } catch (org.sqlite.database.SQLException e) {
            Log.e(TAG, "Cannot store the layout of the phonetic keyboard", e);
        }
    }

    private void importImRowsFromAttachedSource(List<String> tableNames) {
        Set<String> sourceColumns = LimeDatabaseFile.columns(db, "sourceDB", LIME.DB_TABLE_IM);
        if (sourceColumns.contains(LIME.DB_IM_COLUMN_CODE)) {
            // For a single table, all IM records of the file are about it. For multiple tables, import them as-is.
            if (tableNames.size() == 1) {
                db.execSQL("update sourceDB." + LIME.DB_TABLE_IM + " set " + LIME.DB_IM_COLUMN_CODE + "=?",
                        new Object[]{tableNames.get(0)});
            }
            // Remove existing IM rows for incoming codes to avoid PK conflicts
            db.execSQL("delete from " + LIME.DB_TABLE_IM + " where " + LIME.DB_IM_COLUMN_CODE + " in (select "
                    + LIME.DB_IM_COLUMN_CODE + " from sourceDB." + LIME.DB_TABLE_IM + ")");
            // Enumerate columns explicitly and omit `_id` so SQLite assigns fresh
            // AUTOINCREMENT ids; copying source `_id` values risks PK collisions on
            // a heavily-used lime.db.
            // Mirrors the iOS importFromAttachedDB im-merge column list.
            List<String> columns = new ArrayList<>();
            for (String column : new String[]{"code", "title", "desc", "keyboard", "disable", "selkey", "endkey", "spacestyle"}) {
                if (sourceColumns.contains(column)) columns.add(column);
            }
            String list = joinSqlList(columns);
            db.execSQL("insert into " + LIME.DB_TABLE_IM + " (" + list + ") select " + list
                    + " from sourceDB." + LIME.DB_TABLE_IM);
        }
        for (String tableName : tableNames) {
            db.execSQL("insert into " + LIME.DB_TABLE_IM
                + " (code, title, desc) "
                + "select ?, ?, ? where not exists (select 1 from " + LIME.DB_TABLE_IM
                + " where code=? and title=?)",
                new Object[]{
                    tableName,
                    LIME.IM_FULL_NAME,
                    defaultImFullName(tableName, tableName),
                    tableName,
                    LIME.IM_FULL_NAME
                });
        }
    }

    /** Stops a running text import. Its transaction is then rolled back. */
    private void waitForTextImport() {
        // An export has the same flag, and it would then end too early.
        if (importThread == null || !importThread.isAlive()) return;
        threadAborted = true;
        while (importThread.isAlive()) {
            Log.d(TAG, "waiting for loadingMappingThread stopped...");
            SystemClock.sleep(SLEEP_DELAY_100_MS);
        }
    }

    private void importMappingRowsFromAttachedSource(SQLiteDatabase database, String targetTable, String sourceTable) {
        Set<String> targetColumns = tableColumns(database, targetTable);
        Set<String> sourceColumns = tableColumns(database, "sourceDB." + sourceTable);
        if (!targetColumns.contains(LIME.DB_COLUMN_CODE) || !targetColumns.contains(LIME.DB_COLUMN_WORD)
                || !sourceColumns.contains(LIME.DB_COLUMN_CODE) || !sourceColumns.contains(LIME.DB_COLUMN_WORD)) {
            throw new SQLiteException("Mapping import requires code and word columns");
        }

        List<String> insertColumns = new ArrayList<>();
        List<String> selectExpressions = new ArrayList<>();
        addMappingImportColumn(insertColumns, selectExpressions, targetColumns, sourceColumns,
                LIME.DB_COLUMN_CODE, LIME.DB_COLUMN_CODE, null);
        addMappingImportColumn(insertColumns, selectExpressions, targetColumns, sourceColumns,
                LIME.DB_COLUMN_WORD, LIME.DB_COLUMN_WORD, null);
        addMappingImportColumn(insertColumns, selectExpressions, targetColumns, sourceColumns,
                LIME.DB_COLUMN_SCORE, "COALESCE(" + LIME.DB_COLUMN_SCORE + ", 0)", "0");
        addMappingImportColumn(insertColumns, selectExpressions, targetColumns, sourceColumns,
                LIME.DB_COLUMN_BASESCORE, "COALESCE(" + LIME.DB_COLUMN_BASESCORE + ", 0)", "0");
        if (targetTable.equals(LIME.DB_TABLE_PHONETIC) && targetColumns.contains(FIELD_NO_TONE_CODE)) {
            // The file can have no toneless code, or an old one after an edit.
            insertColumns.add(FIELD_NO_TONE_CODE);
            selectExpressions.add("replace(replace(replace(replace(replace(code,'3',''),'4',''),'6',''),'7',''),' ','')");
        } else {
            addMappingImportColumn(insertColumns, selectExpressions, targetColumns, sourceColumns,
                    FIELD_NO_TONE_CODE, FIELD_NO_TONE_CODE, null);
        }
        addMappingImportColumn(insertColumns, selectExpressions, targetColumns, sourceColumns,
                LIME.DB_COLUMN_RELATED, LIME.DB_COLUMN_RELATED, null);

        database.execSQL("insert into " + targetTable + " (" + joinSqlList(insertColumns) + ") "
                + "select " + joinSqlList(selectExpressions)
                + " from sourceDB." + sourceTable
                + " where " + LIME.DB_COLUMN_CODE + " is not null and " + LIME.DB_COLUMN_WORD + " is not null");
    }

    private void addMappingImportColumn(List<String> insertColumns, List<String> selectExpressions,
                                        Set<String> targetColumns, Set<String> sourceColumns,
                                        String columnName, String sourceExpression, String defaultExpression) {
        if (!targetColumns.contains(columnName)) return;
        if (sourceColumns.contains(columnName)) {
            insertColumns.add(columnName);
            selectExpressions.add(sourceExpression);
        } else if (defaultExpression != null) {
            insertColumns.add(columnName);
            selectExpressions.add(defaultExpression);
        }
    }

    private Set<String> tableColumns(SQLiteDatabase database, String tableExpression) {
        Set<String> columns = new HashSet<>();
        try (Cursor cursor = database.rawQuery("select * from " + tableExpression + " limit 0", null)) {
            if (cursor == null) return columns;
            for (String column : cursor.getColumnNames()) {
                columns.add(column);
            }
        }
        return columns;
    }

    private String joinSqlList(List<String> values) {
        StringBuilder builder = new StringBuilder();
        for (int i = 0; i < values.size(); i++) {
            if (i > 0) builder.append(", ");
            builder.append(values.get(i));
        }
        return builder.toString();
    }

    /**
     * Imports the default related words into the present ones. Every present pair stays. A pair that is in
     * both gets the number of the file and keeps its learned score.
     *
     * @param sourcedbfile A database with the default related words
     * @throws LimeFileException if nothing was imported. The existing data is then unchanged.
     */
    public void importDbRelated(File sourcedbfile) {
        importDb(sourcedbfile, null, true, true, true, false);
    }

    /**
     * The button 匯入預設字庫. In LIME 7 the model of the supplied lime.db has the default related words, so the pairs of it that the user
     * deleted come back. Nothing is added to the live file, and what the user taught stays. LIME 6 imports the table {@code related} of
     * the supplied file.
     *
     * @throws LimeFileException if nothing was done
     */
    public void importDefaultRelated() throws IOException {
        if (FirstStart.enabled) {
            File supplied = SuppliedDatabase.file(mContext);
            if (!changePair(live -> LimePairs.restore(live, supplied))) {
                throw new LimeFileException(R.string.error_import_db, "the supplied pairs are not restored");
            }
            return;
        }
        File copy = File.createTempFile("related", ".db", mContext.getCacheDir());
        try {
            SuppliedDatabase.copyTo(mContext, copy);
            importDbRelated(copy);
        } finally {
            LimeDatabaseFile.delete(copy);
        }
    }


    /**
     * Backs up user-learned records to a backup table.
     * 
     * <p>This method creates a backup table (table + "_user") containing all
     * records from the specified table that have a score > 0. The backup table
     * can be used to restore user data after reloading a mapping file.
     *
     * <p>If an older backup was not restored yet, its records stay in the backup.
     *
     * @param table The table name to backup user records from
     * @throws RuntimeException if the records were not saved. The table must then not be cleared.
     */
    public void backupUserRecords(final String table) {
        boolean saved = write(false, () -> {
            saveLearnedWords(table);
            return true;
        });
        if (!saved) throw new SQLiteException("the database file is in use");
    }

    private void saveLearnedWords(String table) {
        if (checkDBConnection()) {
            throw new SQLiteException("the database is not available");
        }
        if (!isValidTableName(table)) {
            Log.e(TAG, "backupUserRecords(): Invalid table name: " + table);
            return;
        }
        db.beginTransaction();
        try {
            LearnedWords.save(db, table);
            db.setTransactionSuccessful();
        } finally {
            db.endTransaction();
        }
    }

    /**
     * Checks if a backup table exists and has records.
     * 
     * <p>This method queries the backup table (table + "_user") to determine
     * if user data backup exists and contains records.
     * 
     * @param table The base table name to check backup for
     * @return true if backup table exists and has records, false otherwise
     */
    public boolean checkBackupTable(String table) {
        if (checkDBConnection()) return false;
        if (table == null || table.isEmpty()) {
            Log.e(TAG, "checkBackupTable(): Table name cannot be null or empty");
            return false;
        }

        String backupTableName = table + "_user";
        Cursor tableCheck = null;
        Cursor cursor = null;
        try {
            tableCheck = db.rawQuery(
                "SELECT name FROM sqlite_master WHERE type='table' AND name=?",
                new String[]{backupTableName});
            boolean tableExists = tableCheck != null && tableCheck.getCount() > 0;
            if (!tableExists) {
                Log.w(TAG, "checkBackupTable(): Backup table not found: " + backupTableName);
                return false;
            }

            cursor = db.rawQuery("select COUNT(*) as total from " + backupTableName, null);
            cursor.moveToFirst();

            int total = getCursorInt(cursor, "total");
            if (total > 0) {
                Log.i("LIME", "Total size :" + total);
                return true;
            }
            return false;
        } catch (SQLiteException s) {
            Log.e(TAG, "Error checking database table existence", s);
            return false;
        } finally {
            if (tableCheck != null) {
                tableCheck.close();
            }
            if (cursor != null) {
                cursor.close();
            }
        }
    }

    /**
     * Drops a backup table if it exists.
     * 
     * <p>This method safely drops a backup table (table + "_user") if it exists.
     * Used for cleanup operations, particularly in tests.
     * 
     * @param table The base table name (e.g., "custom", "cj")
     * @return true if table was dropped or didn't exist, false if error
     */
    public boolean dropBackupTable(String table) {
        return write(false, () -> dropSavedWords(table));
    }

    private boolean dropSavedWords(String table) {
        if (checkDBConnection()) return false;
        
        if (table == null || table.isEmpty()) {
            Log.e(TAG, "dropBackupTable(): Table name cannot be null or empty");
            return false;
        }
        
        if (!isValidTableName(table)) {
            Log.e(TAG, "dropBackupTable(): Invalid table name: " + table);
            return false;
        }
        
        String backupTableName = table + "_user";
        
        try {
            // Check if backup table exists before trying to drop it
            Cursor tableCheck = db.rawQuery(
                "SELECT name FROM sqlite_master WHERE type='table' AND name=?",
                new String[]{backupTableName});
            boolean tableExists = tableCheck != null && tableCheck.getCount() > 0;
            if (tableCheck != null) {
                tableCheck.close();
            }
            
            // Only drop table if it exists
            if (tableExists) {
                db.execSQL("DROP TABLE IF EXISTS " + backupTableName);
                if (DEBUG) {
                    Log.i(TAG, "dropBackupTable(): Dropped backup table: " + backupTableName);
                }
            }
            return true;
        } catch (Exception e) {
            Log.e(TAG, "dropBackupTable(): Error dropping backup table: " + backupTableName, e);
            return false;
        }
    }


    /**
     * Imports a text mapping file into the database table.
     * 
     * <p>This method performs a complete import of a text mapping file (.lime, .cin, or delimited text):
     * <ul>
     *   <li>Reads the file line by line</li>
     *   <li>Identifies the delimiter (comma, tab, pipe, or space)</li>
     *   <li>Supports .cin format files</li>
     *   <li>Parses code, word, score, and basescore</li>
     *   <li>Gets basescore from han converter if not provided</li>
     *   <li>Inserts records in a transaction for performance</li>
     *   <li>Updates IM information (name, source, amount, import date)</li>
     *   <li>Configures keyboard layout for the IM</li>
     * </ul>
     * 
     * <p>The import operation runs in a background thread and reports progress
     * through the provided LIMEProgressListener. The database connection is held
     * during import to prevent concurrent access.
     * 
     * <p>Supported file formats:
     * <ul>
     *   <li>Text files with delimiters: comma, tab, pipe (|), or space</li>
     *   <li>.cin format files (CIN input method format)</li>
     *   <li>.lime format files</li>
     * </ul>
     * 
     * <p>File format: code[delimiter]word[delimiter]score[delimiter]basescore
     * 
     * @param table The table name to import data into (must be valid)
     * @param progressListener Listener for progress updates and completion notification.
     *                        Can be null if progress reporting is not needed.
     * @throws IllegalStateException if filename is not set via setFilename()
     */
    public void importTxtTable(final String table, final LIMEProgressListener progressListener) {
        importTxtTable(table, false, progressListener);
    }

    /**
     * Like {@link #importTxtTable(String, LIMEProgressListener)}.
     *
     * @param keepLearned See {@link #importTable(File, String, boolean)}
     */
    public synchronized void importTxtTable(final String table, final boolean keepLearned,
                                            final LIMEProgressListener progressListener) {

        if (DEBUG)
            Log.i(TAG, "importTxtTable()");
        //Jeremy '12,5,1 !checkDBConnection() when db is restoring or replaced.
        if (checkDBConnection()) {
            if (progressListener != null) {
                progressListener.onError(-1, "Database is not available. Please try to do it later");
            }
            return;
        }

        // Validate table name
        if (!isValidTableName(table)) {
            Log.e(TAG, "importTxtTable(): Invalid table name: " + table);
            if (progressListener != null) {
                progressListener.onError(-1, "Invalid table name: " + table);
            }
            return;
        }

        finish = false;
        progressPercentageDone = 0;
        count = 0;
        if (importThread != null) {
            //threadAborted = true;
            while (importThread.isAlive()) {
                Log.d(TAG, "loadFile():waiting for last loading loadingMappingThread stopped...");
                SystemClock.sleep(SLEEP_DELAY_100_MS);
            }
            importThread = null;
        }

        importThread = new Thread() {

            public void run() {

                String delimiter_symbol = "";

                // Reset Database Table		
                //SQLiteDatabase db = getSqliteDb(false);
                if (DEBUG)
                    Log.i(TAG, "importTxtTable loadingMappingThread starting...");


                boolean isCinFormat = false;
                boolean isRelatedTable = table.equals(LIME.DB_TABLE_RELATED);

                if (filename == null || !filename.isFile()) {
                    failTextImport(progressListener, "no source file", null);
                    return;
                }

                String version = "";
                String imname = "";
                String line;
                String endkey = "";
                String limeendkey = "";
                String selkey = "";
                String spacestyle = "";
                boolean escapedFormat = false;
                StringBuilder imkeys = new StringBuilder();
                StringBuilder imkeynames = new StringBuilder();
                String imkeysHeader = "";
                String imkeynamesHeader = "";


                // Check if source file is .cin format
                if (filename.getName().toLowerCase(Locale.US).endsWith(".cin")) {
                    isCinFormat = true;
                }

                // Base on first 100 line to identify the Delimiter
                try {
                    int wrongLine = firstLineThatIsNotUtf8(filename);
                    if (wrongLine > 0) {
                        Log.e(TAG, "importTxtTable(): line " + wrongLine + " is not UTF-8");
                        if (progressListener != null) {
                            progressListener.onError(-1, mContext.getString(R.string.error_import_not_utf8, wrongLine));
                        }
                        return;
                    }
                    // Prepare Source File
                    BufferedReader buf = openText(filename);
                    int i = 0;
                    final int maxLinesToProcess = 100; // Maximum lines to process in a batch
                    List<String> templist = new ArrayList<>();
                    while ((line = buf.readLine()) != null
                            && !isCinFormat) {
                        if (line.trim().isEmpty() || line.trim().startsWith("#")) {
                            continue;
                        }
                        templist.add(line);
                        if (i >= maxLinesToProcess) {
                            break;
                        } else {
                            i++;
                        }
                    }
                    delimiter_symbol = identifyDelimiter(templist);
                    templist.clear();
                    buf.close();
                } catch (Exception e) {
                    failTextImport(progressListener, "source file reading error", e);
                    return;
                }

                //HashSet<String> codeList = new HashSet<>();

                //db = getSqliteDb(false);

                //Jeremy '12,4,10 db will locked after beginTransaction();

                //Jeremy '15,5,23 new database on hold mechanism.
                Exception failure = null;
                List<LimePairs.Pair> back = new ArrayList<>();
                List<LimePairs.Pair> removed = isRelatedTable ? removedPairs() : back;
                if (!keepLearned) LD_SEARCH.finishWriting(); // A pick from before must not count for the new table.
                holdDBConnection();
                db.beginTransaction();

                try {
                    boolean keep = keepLearned && !isRelatedTable;
                    if (keep) LearnedWords.save(db, table);
                    // The old words go in the same transaction as the new ones come.
                    db.delete(table, null, null);
                    if (isRelatedTable) RelatedList.empty(db);
                    else if (!keep || LearnedWords.waits(db, table)) LearnedWords.forget(db, table);
                    FirstStart.runAgain(db);
                    if (table.equals(LIME.DB_TABLE_PHONETIC)) {
                        if (DEBUG) Log.i(TAG, "loadfile(), build code3r index.");
                        db.execSQL("DROP INDEX IF EXISTS phonetic_idx_code3r");
                        mLIMEPref.setParameter("checkLDPhonetic", "doneV2");
                        db.execSQL("CREATE INDEX phonetic_idx_code3r ON phonetic(code3r)");
                    }
                    // No synchronized method of this class from here on: another thread can hold the lock
                    // of this object while it waits for this transaction.
                    db.delete(LIME.DB_TABLE_IM, LIME.DB_IM_COLUMN_CODE + "=?", new String[]{table});

                    // Prepare Source File
                    progressStatus = mContext.getString(R.string.l3_database_loading);
                    long fileLength = filename.length();
                    long processedLength = 0;
                    BufferedReader buf = openText(filename);
                    boolean inChardefBlock = false;
                    boolean inKeynameBlock = false;
                    ImportScores importScores = new ImportScores();
                    //String precode = "";

                    while ((line = buf.readLine()) != null && !threadAborted) {
                        processedLength += line.getBytes().length + 2; // +2 for the eol mark.
                        progressPercentageDone = (int) ((float) processedLength / (float) fileLength * LIME.PROGRESS_COMPLETE_PERCENT);
                        progressStatus = mContext.getString(R.string.l3_database_loading_records) + progressPercentageDone + "%";

                        //Log.i(TAG, line + " / " + delimiter_symbol.equals(" ") + " / " + line.indexOf(delimiter_symbol));
                        //if(DEBUG)
                        //	Log.i(TAG, "loadFile():loadFile()"+ progressPercentageDone +"% processed"
                        //			+ ". processedLength:" + processedLength + ". fileLength:" + fileLength + ", threadAborted=" + threadAborted);
                        if (progressPercentageDone > 99) progressPercentageDone = 99;

                        if (delimiter_symbol.equals(" ") && !line.contains(delimiter_symbol)) {
                            continue;
                        }

                        if (delimiter_symbol.equals(" ")) {
                            line = line.replaceAll(" {5}", " ");
                            line = line.replaceAll(" {4}", " ");
                            line = line.replaceAll(" {3}", " ");
                            line = line.replaceAll(" {2}", " ");
                        }

                        if (line.length() < 3) {
                            continue;
                        }

						/*
						 * If source is cin format start from the tag %chardef
						 * begin until %chardef end
						 */
                        if (isCinFormat) {
                            boolean bChardef = line.trim().toLowerCase(Locale.US).startsWith("%chardef");
                            boolean bKeyname = line.trim().toLowerCase(Locale.US).startsWith("%keyname");
                            if (!(inChardefBlock || inKeynameBlock)) {
                                // Modified by Jeremy '10, 3, 28. Some .cin have
                                // double space between $chardef and begin or
                                // end
                                boolean bBegin = line.trim().toLowerCase(Locale.US).endsWith("begin");
                                if (bChardef && bBegin
                                        ) {
                                    inChardefBlock = true;
                                }
                                if (bKeyname && bBegin
                                        ) {
                                    inKeynameBlock = true;
                                }
                                // Add by Jeremy '10, 3 , 27
                                // use %cname as mapping_version of .cin
                                // Jeremy '11,6,5 add selkey, endkey and spacestyle support
                                if (!(line.trim().toLowerCase(Locale.US).startsWith("%version")
                                        || line.trim().toLowerCase(Locale.US).startsWith("%cname")
                                        || line.trim().toLowerCase(Locale.US).startsWith("%selkey")
                                        || line.trim().toLowerCase(Locale.US).startsWith("%endkey")
                                        || line.trim().toLowerCase(Locale.US).startsWith("%limeendkey")
                                        || line.trim().toLowerCase(Locale.US).startsWith("%spacestyle")
                                )) {
                                    continue;
                                }
                            }
                            boolean bEnd = line.trim().toLowerCase(Locale.US).endsWith("end");
                            if (bKeyname && bEnd
                                    ) {
                                inKeynameBlock = false;
                                continue;
                            }
                            if (bChardef && bEnd
                                    ) {
                                break;
                            }
                            // Skip .cin comment lines (lines starting with '#').
                            // Without this, comment lines like "# Begin" inside the
                            // %chardef begin/end block were imported as mappings
                            // where code="#" and word="Begin"/"End"/etc.
                            if (line.trim().startsWith("#")) {
                                continue;
                            }
                        }

                        if (line.trim().isEmpty()) {
                            continue;
                        }
                        if (!isCinFormat && line.trim().startsWith("#")) {
                            continue;
                        }
                        //else { line.length() }

                        try {
                            if (!isCinFormat && line.trim().startsWith("@")) {
                                List<String> metaParts = splitLimeMetadataFields(line, escapedFormat);
                                if (metaParts.size() >= 2) {
                                    String metaKey = metaParts.get(0).trim().toLowerCase(Locale.US);
                                    String metaValue = metaParts.get(1).trim();
                                    if ("@format@".equals(metaKey)) {
                                        escapedFormat = "lime-text-v2".equalsIgnoreCase(metaValue);
                                        continue;
                                    } else if ("@version@".equals(metaKey)) {
                                        version = metaValue;
                                        continue;
                                    } else if ("@cname@".equals(metaKey)) {
                                        imname = metaValue;
                                        if (version.isEmpty()) version = imname;
                                        continue;
                                    } else if ("@selkey@".equals(metaKey)) {
                                        selkey = metaValue;
                                        continue;
                                    } else if ("@endkey@".equals(metaKey)) {
                                        endkey = metaValue;
                                        continue;
                                    } else if ("@limeendkey@".equals(metaKey)) {
                                        limeendkey = metaValue;
                                        continue;
                                    } else if ("@spacestyle@".equals(metaKey)) {
                                        spacestyle = metaValue;
                                        continue;
                                    } else if ("@imkeys@".equals(metaKey)) {
                                        imkeysHeader = metaValue;
                                        continue;
                                    } else if ("@imkeynames@".equals(metaKey)) {
                                        imkeynamesHeader = metaValue;
                                        continue;
                                    }
                                }
                                continue;
                            }

                            // Handle related table import format: pword|cword|basescore|userscore
                            if (isRelatedTable && delimiter_symbol.equals("|")) {
                                try {
                                    List<String> parts = splitEscapedFields(line, delimiter_symbol, escapedFormat);
                                    if (parts.size() >= 4) {
                                        String pword = parts.get(0).trim();
                                        String cword = parts.get(1).trim();
                                        int basescore = 0;
                                        int userscore = 0;
                                        
                                        try {
                                            basescore = Integer.parseInt(parts.get(2).trim());
                                        } catch (NumberFormatException e) {
                                            if (DEBUG) Log.e(TAG, "Error parsing basescore from line: " + line, e);
                                        }
                                        
                                        try {
                                            userscore = Integer.parseInt(parts.get(3).trim());
                                        } catch (NumberFormatException e) {
                                            if (DEBUG) Log.e(TAG, "Error parsing userscore from line: " + line, e);
                                        }
                                        
                                        if (!pword.isEmpty() && !cword.isEmpty()) {
                                            ContentValues cv = new ContentValues();
                                            cv.put(LIME.DB_RELATED_COLUMN_PWORD, pword);
                                            cv.put(LIME.DB_RELATED_COLUMN_CWORD, cword);
                                            cv.put(LIME.DB_RELATED_COLUMN_BASESCORE, basescore);
                                            cv.put(LIME.DB_RELATED_COLUMN_USERSCORE, userscore);
                                            long insertResult = db.insertOrThrow(table, null, cv);
                                            if (insertResult != -1) {
                                                count++;
                                            } else {
                                                if (DEBUG) Log.w(TAG, "Failed to insert related record: " + pword + "|" + cword);
                                            }
                                        }
                                        continue; // Skip regular parsing for related table
                                    } else if (parts.size() == 3) {
                                        // Legacy format: pword+cword|basescore|userscore (backward compatibility)
                                        String pwordCword = parts.get(0).trim();
                                        int basescore = 0;
                                        int userscore = 0;
                                        
                                        try {
                                            basescore = Integer.parseInt(parts.get(1).trim());
                                        } catch (NumberFormatException e) {
                                            if (DEBUG) Log.e(TAG, "Error parsing basescore from line: " + line, e);
                                        }
                                        
                                        try {
                                            userscore = Integer.parseInt(parts.get(2).trim());
                                        } catch (NumberFormatException e) {
                                            if (DEBUG) Log.e(TAG, "Error parsing userscore from line: " + line, e);
                                        }
                                        
                                        // Try to split pword+cword: heuristic - try first 1-2 characters as pword
                                        // This is not perfect but handles common cases
                                        String pword = "";
                                        String cword = "";
                                        
                                        if (!pwordCword.isEmpty()) {
                                            String[] relatedWords = splitLeadingCodePoint(pwordCword);
                                            pword = relatedWords[0];
                                            cword = relatedWords[1];
                                            // If cword is empty or too short, try 2 characters for pword
                                            if (cword.isEmpty() && pwordCword.length() > 2) {
                                                int end = pwordCword.offsetByCodePoints(0, Math.min(2, pwordCword.codePointCount(0, pwordCword.length())));
                                                pword = pwordCword.substring(0, end);
                                                cword = pwordCword.substring(end);
                                            }
                                        }
                                        
                                        if (!pword.isEmpty() && !cword.isEmpty()) {
                                            ContentValues cv = new ContentValues();
                                            cv.put(LIME.DB_RELATED_COLUMN_PWORD, pword);
                                            cv.put(LIME.DB_RELATED_COLUMN_CWORD, cword);
                                            cv.put(LIME.DB_RELATED_COLUMN_BASESCORE, basescore);
                                            cv.put(LIME.DB_RELATED_COLUMN_USERSCORE, userscore);
                                            long insertResult = db.insertOrThrow(table, null, cv);
                                            if (insertResult != -1) {
                                                count++;
                                            } else {
                                                if (DEBUG) Log.w(TAG, "Failed to insert related record (legacy format): " + pwordCword);
                                            }
                                        }
                                        continue; // Skip regular parsing for related table
                                    }
                                } catch (SQLiteException e) {
                                    throw e; // for example a full disk, not a wrong line
                                } catch (Exception e) {
                                    if (DEBUG) Log.e(TAG, "Error parsing related table line: " + line, e);
                                    continue;
                                }
                            }

                            int source_score = 0, source_basescore = 0;
                            // Whether the record carried an explicit basescore field. A present
                            // field (including an explicit 0 = "low base priority") is authoritative
                            // and preserved; only an ABSENT field is filled from the frequency table.
                            // See CIN_LIME_SPEC §2.5.1.
                            boolean hasBaseScoreField = false;
                            String code = null, word = null;
                            String cinLine = null;
                            if (isCinFormat) {
                                cinLine = line.trim();
                                line = cinLine.replaceAll("[ \\t]+", "\t");
                                List<String> parts = splitEscapedFields(line, "\t", false);
                                hasBaseScoreField = parts.size() > 3;
                                try {
                                    code = parts.get(0);
                                    word = parts.get(1);
                                } catch (Exception e) {
                                    if (DEBUG) Log.e(TAG, "Error parsing CIN line: " + line, e);
                                    continue;
                                }
                                try {
                                    // Simply ignore error and try to load score and basescore values
                                    source_score = Integer.parseInt(parts.get(2).trim());
                                    source_basescore = Integer.parseInt(parts.get(3).trim());
                                } catch (Exception e) {
                                    if (DEBUG) Log.e(TAG, "Error parsing score values from line: " + line, e);
                                }
                            } else {
                                List<String> parts = splitEscapedFields(line, delimiter_symbol, escapedFormat);
                                hasBaseScoreField = parts.size() > 3;
                                try {
                                    code = parts.get(0);
                                    word = parts.get(1);
                                } catch (Exception e) {
                                    if (DEBUG) Log.e(TAG, "Error parsing line with delimiter: " + line, e);
                                    continue;
                                }
                                try {
                                    // Simply ignore error and try to load score and basescore values
                                    source_score = Integer.parseInt(parts.get(2).trim());
                                    source_basescore = Integer.parseInt(parts.get(3).trim());
                                } catch (Exception e) {
                                    if (DEBUG) Log.e(TAG, "Error parsing score values from line: " + line, e);
                                }
                            }
                            if (code == null || code.trim().isEmpty()) {
                                continue;
                            } else {
                                code = code.trim();
                            }
                            if (word == null || word.trim().isEmpty()) {
                                continue;
                            } else {
                                word = word.trim();
                            }

                            String codeLower = code.toLowerCase(Locale.US);
                            boolean escapedMetadataCode = escapedFormat && line.trim().startsWith("\\%");
                            String metadataWord = word.trim();
                            if (!escapedMetadataCode && codeLower.startsWith("%") && cinLine != null
                                    && cinLine.length() > code.length()) {
                                metadataWord = cinLine.substring(code.length()).trim();
                            }

                            if (!escapedMetadataCode && codeLower.equals("%version")) {
                                version = metadataWord;
                                continue;
                            } else if (!escapedMetadataCode && codeLower.equals("%cname")) {
                                imname = metadataWord;
                                if (version.isEmpty()) version = imname;
                                continue;
                            } else if (!escapedMetadataCode && codeLower.equals("%selkey")) {
                                selkey = metadataWord;
                                if (DEBUG) Log.i(TAG, "loadfile(): selkey:" + selkey);
                                continue;
                            } else if (!escapedMetadataCode && codeLower.equals("%endkey")) {
                                endkey = metadataWord;
                                if (DEBUG) Log.i(TAG, "loadfile(): endkey:" + endkey);
                                continue;
                            } else if (!escapedMetadataCode && codeLower.equals("%limeendkey")) {
                                limeendkey = metadataWord;
                                if (DEBUG) Log.i(TAG, "loadfile(): limeendkey:" + limeendkey);
                                continue;
                            } else if (!escapedMetadataCode && codeLower.equals("%spacestyle")) {
                                spacestyle = metadataWord;
                                continue;
                            } else {
                                code = codeLower;
                            }

                            if (inKeynameBlock) {  //Jeremy '11,6,5 preserve keyname blocks here.
                                imkeys.append(code.toLowerCase(Locale.US).trim());
                                String c = word.trim();
                                if (!c.isEmpty()) {
                                    if (imkeynames.length() == 0)
                                        imkeynames = new StringBuilder(c);
                                    else
                                        imkeynames.append("|").append(c);
                                }

                            } else {
                                count++;
                                ContentValues cv = new ContentValues();
                                cv.put(FIELD_CODE, code);

                                if (table.equals(LIME.DB_TABLE_PHONETIC)) {
                                    cv.put(FIELD_NO_TONE_CODE, code.replaceAll("[3467 ]", ""));
                                }
                                cv.put(FIELD_WORD, word);
                                cv.put(FIELD_SCORE, source_score);
                                if (!hasBaseScoreField) {
                                    source_basescore = getBaseScore(word);
                                }
                                cv.put(FIELD_BASESCORE,
                                        importScores.next(code, word, hasBaseScoreField, source_basescore));
                                db.insertOrThrow(table, null, cv);
                            }

                        } catch (StringIndexOutOfBoundsException e) {
                            if (DEBUG) Log.e(TAG, "String index out of bounds", e);
                        }
                    }

                    buf.close();

                    if (threadAborted) throw new IllegalStateException("the import was stopped");
                    if (count == 0) throw new IllegalStateException("no words in the file");

                    // Fill IM information into the IM Table
                    progressPercentageDone = LIME.PROGRESS_COMPLETE_PERCENT;
                    finish = true;

                    mLIMEPref.setParameter("_table", "");

                    writeStandardIMKeyRow(db, table, "source", filename.getName());
                    if (version.isEmpty()) {
                        version = filename.getName();
                    }
                    version = ownVersion(version);
                    writeStandardIMKeyRow(db, table, "version", version);
                    if (imname.isEmpty()) {
                        writeStandardIMKeyRow(db, table, "name", defaultImFullName(table, filename.getName()));
                    } else {
                        writeStandardIMKeyRow(db, table, "name", imname);
                    }
                    writeStandardIMKeyRow(db, table, "amount", String.valueOf(count));
                    writeStandardIMKeyRow(db, table, "import", new Date().toString()); //Jeremy '12,4,21 toLocaleString() is deprecated

                    if (DEBUG)
                        Log.i("limedb:loadfile()", "Fianlly section: source:"
                                + getImConfig(table, "source") + " amount:" + getImConfig(table, "amount"));

                    // Fill standard IM defaults by destination table, not by source filename.
                    // Imported metadata/keyname blocks always win. Defaults only fill missing fields.
                    if (!selkey.isEmpty()) writeStandardIMKeyRow(db, table, "selkey", selkey);
                    if (!endkey.isEmpty()) writeStandardIMKeyRow(db, table, "endkey", endkey);
                    if (!limeendkey.isEmpty()) writeStandardIMKeyRow(db, table, LIME.IM_LIME_ENDKEY, limeendkey);
                    if (!spacestyle.isEmpty()) writeStandardIMKeyRow(db, table, "spacestyle", spacestyle);

                    boolean hasImportedImkeys = !imkeysHeader.isEmpty() || !imkeys.toString().isEmpty();
                    boolean hasImportedImkeynames = !imkeynamesHeader.isEmpty() || !imkeynames.toString().isEmpty();

                    if (!imkeysHeader.isEmpty()) writeStandardIMKeyRow(db, table, "imkeys", imkeysHeader);
                    else if (!imkeys.toString().isEmpty()) writeStandardIMKeyRow(db, table, "imkeys", imkeys.toString());
                    if (!imkeynamesHeader.isEmpty()) writeStandardIMKeyRow(db, table, "imkeynames", imkeynamesHeader);
                    else if (!imkeynames.toString().isEmpty()) writeStandardIMKeyRow(db, table, "imkeynames", imkeynames.toString());

                    if (table.equals(LIME.DB_TABLE_PHONETIC)) {
                        if (selkey.isEmpty()) writeStandardIMKeyRow(db, table, "selkey", "123456789");
                        if (endkey.isEmpty()) writeStandardIMKeyRow(db, table, "endkey", "3467'[]\\=<>?:\"{}|~!@#$%^&*()_+");
                    } else if (table.equals(LIME.DB_TABLE_ARRAY)) {
                        if (selkey.isEmpty()) writeStandardIMKeyRow(db, table, "selkey", "1234567890");
                    }
                    // LIME DB 105 goal 1: imkeys/imkeynames defaults extracted into
                    // applyStandardIMKeyDefaults so the restore-backfill ensure path
                    // (ensureStandardIMKeyMetadata) shares the exact same literal values.
                    // Behavior-preserving: writes via the shared static `db` field, same as
                    // the setImConfig calls this replaces (db is still open here, outside the
                    // main mapping-row transaction which already ended above).
                    applyStandardIMKeyDefaults(db, table, hasImportedImkeys, hasImportedImkeynames);
                    if (DEBUG)
                        Log.i(TAG, "importTxtTable():update IM info: imkeys:" + imkeys + " imkeynames:" + imkeynames);


                    // '11,5,23 by Jeremy: Preset keyboard info by table name.
                    Keyboard kConfig = getKeyboardConfig(getDefaultKeyboardCodeForImportedIM(table));
                    if (kConfig == null) {    // Safety fallback: every imported IM must get a keyboard row.
                        kConfig = getKeyboardConfig("lime");
                    }
                    if (kConfig != null) {
                        ContentValues keyboard = new ContentValues();
                        keyboard.put(LIME.DB_IM_COLUMN_CODE, table);
                        keyboard.put(LIME.DB_IM_COLUMN_TITLE, LIME.DB_KEYBOARD);
                        keyboard.put(LIME.DB_IM_COLUMN_DESC, kConfig.getDescription());
                        keyboard.put(LIME.DB_IM_COLUMN_KEYBOARD, kConfig.getCode());
                        db.insertOrThrow(LIME.DB_TABLE_IM, null, keyboard);
                    }
                    if (keep) {
                        progressStatus = mContext.getString(R.string.setup_im_restore_learning_data);
                        LearnedWords.putBack(db, table);
                    }
                    keepIfInTable(removed, back, LIME.DB_TABLE_RELATED);
                    db.setTransactionSuccessful();
                } catch (Exception e) {
                    failure = e;
                } finally {
                    if (DEBUG) Log.i(TAG, "loadfile(): main import loop final section");
                    closeScores();
                    try {
                        db.endTransaction();
                    } catch (RuntimeException e) {
                        failure = e; // for example a full disk
                    }
                    //mLIMEPref.holdDatabaseCoonection(false); // Jeremy '12,4,10 reset mapping_loading status
                    unHoldDBConnection();
                }

                // Only now the transaction is really written or taken back.
                if (failure == null) {
                    allow(back);
                    createCodeIndexes(Collections.singletonList(table));
                    if (!keepLearned && !isRelatedTable) learnedDataChanged();
                    tableDecided(table, false);
                    importSucceeded = true;
                    mLIMEPref.resetStartupConfigVersion();
                } else {
                    count = 0;
                    failTextImport(progressListener, "the old table stays", failure);
                }

                //finishing

            }
        };


        Thread reportProgressThread = new Thread() {
            public void run() {
                if (progressListener == null) {
                    // If no progress listener, just wait for loading thread to complete
                    while (importThread.isAlive()) {
                        SystemClock.sleep(SLEEP_DELAY_100_MS);
                    }
                    return;
                }

                long interval = progressListener.progressInterval();
                while (importThread.isAlive()) {
                    SystemClock.sleep(interval);
                    progressListener.onProgress(progressPercentageDone, 0, progressStatus);
                }
                progressPercentageDone = 100;
                progressListener.onPostExecute(importSucceeded, null, 0);

            }

        };


        threadAborted = false;
        importSucceeded = false;
        importThread.start();
        reportProgressThread.start();
    }


    /**
     * The number of the first line that is not UTF-8 or contains a NUL, or 0 if the file is good. A reader would put
     * another character there without an error, and a wrong table would replace the good one. The lines of UTF-16
     * can be valid UTF-8 by chance, but they contain NUL.
     */
    private static int firstLineThatIsNotUtf8(File file) throws IOException {
        CharsetDecoder decoder = StandardCharsets.UTF_8.newDecoder(); // Reports wrong bytes.
        ByteArrayOutputStream line = new ByteArrayOutputStream();
        try (InputStream input = new BufferedInputStream(new FileInputStream(file))) {
            for (int number = 1; ; number++) {
                line.reset();
                int next;
                while ((next = input.read()) != -1 && next != '\n') {
                    if (next == 0) return number;
                    line.write(next);
                }
                try {
                    decoder.decode(ByteBuffer.wrap(line.toByteArray()));
                } catch (CharacterCodingException e) {
                    return number;
                }
                if (next == -1) return 0;
            }
        }
    }

    /** Opens a UTF-8 text after its BOM, if it has one. */
    private static BufferedReader openText(File file) throws IOException {
        BufferedReader reader = new BufferedReader(new InputStreamReader(new FileInputStream(file), StandardCharsets.UTF_8));
        reader.mark(1);
        if (reader.read() != 0xFEFF) reader.reset();
        return reader;
    }

    private void failTextImport(LIMEProgressListener listener, String detail, Exception cause) {
        Log.e(TAG, "importTxtTable(): " + detail, cause);
        if (listener != null) listener.onError(-1, mContext.getString(R.string.error_import_db));
    }


    /**
     * Identifies the delimiter used in a mapping file.
     * 
     * <p>This method analyzes the first lines of a file to determine which
     * delimiter is used: comma, tab, pipe (|), or space. It counts occurrences
     * of each delimiter and returns the most common one.
     * 
     * <p>This is used internally during file loading to correctly parse the file format.
     * 
     * @param src List of sample lines from the file (typically first 100 lines)
     * @return The identified delimiter: ",", "\t", "|", or " " (space)
     */
    private String identifyDelimiter(List<String> src) {

        int commaCount = 0;
        int tabCount = 0;
        int pipeCount = 0;
        int spaceCount = 0;

        for (String line : src) {
            if (line.contains("\t")) {
                tabCount++;
            }
            if (line.contains(",")) {
                commaCount++;
            }
            if (line.contains("|")) {
                pipeCount++;
            }
            if (line.contains(" ")) {
                spaceCount++;
            }
        }
        if (commaCount >= tabCount && commaCount >= pipeCount && commaCount >= spaceCount) {
            return ",";
        } else if (tabCount >= commaCount && tabCount >= pipeCount && tabCount >= spaceCount) {
            return "\t";
        } else if (pipeCount >= tabCount && pipeCount >= commaCount && pipeCount >= spaceCount) {
            return "|";
        } else {
            return " ";
        }

    }

    private List<String> splitLimeMetadataFields(String line, boolean escapedFormat) {
        String[] delimiters = {"|", "\t", ",", " "};
        for (String delimiter : delimiters) {
            List<String> parts = splitEscapedFields(line, delimiter, escapedFormat);
            if (parts.size() >= 2 && parts.get(0).trim().startsWith("@")) {
                if (parts.size() == 2) {
                    return parts;
                }
                List<String> merged = new ArrayList<>();
                merged.add(parts.get(0));
                StringBuilder value = new StringBuilder(parts.get(1));
                for (int i = 2; i < parts.size(); i++) {
                    value.append(delimiter).append(parts.get(i));
                }
                merged.add(value.toString());
                return merged;
            }
        }
        List<String> fallback = new ArrayList<>();
        fallback.add(line);
        return fallback;
    }

    private String defaultImFullName(String table, String fallback) {
        if (table != null) {
            for (int i = 0; i < LIME.IM_CODES.length && i < LIME.IM_FULL_NAMES.length; i++) {
                if (table.equals(LIME.IM_CODES[i])) {
                    return LIME.IM_FULL_NAMES[i];
                }
            }
        }
        return fallback;
    }

    private List<String> splitEscapedFields(String line, String delimiter, boolean escapedFormat) {
        List<String> result = new ArrayList<>();
        if (delimiter == null || delimiter.isEmpty()) {
            result.add(decodeEscapedField(line, escapedFormat));
            return result;
        }

        char delimiterChar = delimiter.charAt(0);
        StringBuilder field = new StringBuilder();
        boolean escaping = false;
        for (int i = 0; i < line.length(); i++) {
            char c = line.charAt(i);
            if (escapedFormat && escaping) {
                field.append(decodeEscapedChar(c));
                escaping = false;
            } else if (escapedFormat && c == '\\') {
                escaping = true;
            } else if (c == delimiterChar) {
                result.add(field.toString());
                field.setLength(0);
            } else {
                field.append(c);
            }
        }
        if (escapedFormat && escaping) {
            field.append('\\');
        }
        result.add(field.toString());
        return result;
    }

    private String decodeEscapedField(String value, boolean escapedFormat) {
        if (!escapedFormat || value == null || value.indexOf('\\') < 0) {
            return value;
        }
        StringBuilder out = new StringBuilder();
        boolean escaping = false;
        for (int i = 0; i < value.length(); i++) {
            char c = value.charAt(i);
            if (escaping) {
                out.append(decodeEscapedChar(c));
                escaping = false;
            } else if (c == '\\') {
                escaping = true;
            } else {
                out.append(c);
            }
        }
        if (escaping) {
            out.append('\\');
        }
        return out.toString();
    }

    private char decodeEscapedChar(char c) {
        if (c == 't') return '\t';
        if (c == 'n') return '\n';
        return c;
    }

    private String escapeField(String value, String delimiter) {
        if (value == null) {
            return "";
        }
        char delimiterChar = (delimiter == null || delimiter.isEmpty()) ? '|' : delimiter.charAt(0);
        StringBuilder out = new StringBuilder();
        for (int i = 0; i < value.length(); i++) {
            char c = value.charAt(i);
            if (c == '\\') out.append("\\\\");
            else if (c == delimiterChar) out.append('\\').append(c);
            else if (c == '@') out.append("\\@");
            else if (c == '%') out.append("\\%");
            else if (c == '\t') out.append("\\t");
            else if (c == '\n') out.append("\\n");
            else out.append(c);
        }
        return out.toString();
    }

    private boolean needsEscapedField(String value, String delimiter, boolean codeField) {
        if (value == null) {
            return false;
        }
        char delimiterChar = (delimiter == null || delimiter.isEmpty()) ? '|' : delimiter.charAt(0);
        String lower = value.toLowerCase(Locale.US);
        return value.indexOf(delimiterChar) >= 0
                || value.indexOf('\\') >= 0
                || value.indexOf('\t') >= 0
                || value.indexOf('\n') >= 0
                || (codeField && value.startsWith("@"))
                || (codeField && (lower.startsWith("%version")
                || lower.startsWith("%cname")
                || lower.startsWith("%selkey")
                || lower.startsWith("%endkey")
                || lower.startsWith("%limeendkey")
                || lower.startsWith("%spacestyle")));
    }

   /* */

    /**
     * Checks if a specific mapping exists in the database.
     * 
     * <p>This private method queries the database to find a mapping record
     * matching the given code and optionally word. Used internally during
     * add/update operations to determine if a record already exists.
     * 
     * @param db The database to query
     * @param table The table name to search
     * @param code The input code to search for
     * @param word The output word to search for, or null/empty to match any word
     * @return Mapping object if found, null otherwise
     */
    private Mapping isMappingExistOnDB(SQLiteDatabase db, String table, String code, String word) {
        if (DEBUG)
            Log.i(TAG, "isMappingExistOnDB(), code = '" + code + "'");
        Mapping munit = null;
        if (code != null && !code.trim().isEmpty()) {


            Cursor cursor;
            if (word == null || word.trim().isEmpty()) {
                cursor = db.query(table, null, FIELD_CODE + " = ?", new String[]{code}, null, null, null, null);
            } else {
                cursor = db.query(table, null, FIELD_CODE + " = ? AND " + FIELD_WORD + " = ?", new String[]{code, word},
                        null, null, null, null);
            }
            if (cursor != null) {
                if (cursor.moveToFirst()) {
                    munit = new Mapping();
                    //int idColumn = cursor.getColumnIndex(FIELD_ID);
                    //int codeColumn = cursor.getColumnIndex(FIELD_CODE);
                    //int wordColumn = cursor.getColumnIndex(FIELD_WORD);
                    //int scoreColumn = cursor.getColumnIndex(FIELD_SCORE);
                    //int relatedColumn = cursor.getColumnIndex(FIELD_RELATED);

                    munit.setId(getCursorString(cursor, FIELD_ID));
                    munit.setCode(getCursorString(cursor, FIELD_CODE));
                    munit.setWord(getCursorString(cursor, FIELD_WORD));
                    munit.setScore(getCursorInt(cursor, FIELD_SCORE));
                    //munit.setHighLighted(cursor.getString(relatedColumn));
                    //munit.setHighLighted(false);
                    munit.setExactMatchToCodeRecord();
                    if (DEBUG)
                        Log.i(TAG, "isMappingExistOnDB(), mapping is exist");
                } else if (DEBUG)
                    Log.i(TAG, "isMappingExistOnDB(), mapping is not exist");

                cursor.close();
            }

        }
        return munit;
    }





    /**
     * Checks if a related phrase record exists in the user dictionary.
     * 
     * <p>This method queries the related table to find a record matching
     * the parent word and child word combination. Used to determine if a
     * phrase should be added as new or updated as existing.
     * 
     * @param pword The parent word (previous word in phrase)
     * @param cword The child word (next word in phrase), or null to check for frequency record
     * @return Mapping object if found, null otherwise
     */
    public Mapping isRelatedPhraseExist(String pword, String cword) {

        long startTime=0;
        if (DEBUG) {
            startTime = System.currentTimeMillis();
            Log.i(TAG,"isRelatedPhraseExist(): pword='" + pword + ", cword=" + cword );
        }
        if (checkDBConnection()) return null;
        Mapping munit = null;

        //SQLiteDatabase db = this.getSqliteDb(true);
        try {
            munit = isRelatedPhraseExistOnDB(db, pword, cword);

        } catch (Exception e) {

            Log.e(TAG, "Error in database operation", e);
        }

        if (DEBUG) {

            Log.i(TAG,"isRelatedPhraseExist(): time elapsed = " + (System.currentTimeMillis() - startTime) );
        }

        return munit;
    }

    /**
     * Jeremy '12/4/16 core of isUserDictExist()
     */
    private Mapping isRelatedPhraseExistOnDB(SQLiteDatabase db, String pword, String cword) {

        Mapping munit = null;
        if (pword != null && !pword.trim().isEmpty()) {
            Cursor cursor;

            if (cword == null || cword.trim().isEmpty()) {
                cursor = db.query(LIME.DB_TABLE_RELATED, null,
                        FIELD_DIC_pword + " = ? AND " + FIELD_DIC_cword + " IS NULL",
                        new String[]{pword}, null, null, null, null);
            } else {
                cursor = db.query(LIME.DB_TABLE_RELATED, null,
                        FIELD_DIC_pword + " = ? AND " + FIELD_DIC_cword + " = ?",
                        new String[]{pword, cword}, null, null, null, null);
            }

            if (cursor.moveToFirst()) {
                munit = new Mapping();
                munit.setId(getCursorString(cursor, LIME.DB_RELATED_COLUMN_ID));
                munit.setPword(getCursorString(cursor, LIME.DB_RELATED_COLUMN_PWORD));
                munit.setWord(getCursorString(cursor, LIME.DB_RELATED_COLUMN_CWORD));
                munit.setBasescore(getCursorInt(cursor, LIME.DB_RELATED_COLUMN_BASESCORE));
                munit.setScore(getCursorInt(cursor, LIME.DB_RELATED_COLUMN_USERSCORE));
                munit.setRelatedPhraseRecord();

            }
            cursor.close();


        }
        return munit;
    }

    /**
     * Resets all IM information for the specified input method.
     * 
     * <p>This method deletes all records from the im table for the given IM code.
     * Used when reloading an input method to clear old configuration.
     * 
     * @param im The IM code to reset (e.g., LIME.DB_TABLE_PHONETIC, LIME.DB_TABLE_DAYI, "custom")
     */
    public void resetImConfig(String im) {
        write(() -> resetImConfigNow(im));
    }

    private synchronized void resetImConfigNow(String im) {
        //Jeremy '12,5,1
        if (checkDBConnection()) return;
        //String removeString = "DELETE FROM im WHERE code='" + im + "'";
        //db.execSQL(removeString);
        // Define the WHERE clause with a placeholder
        String selection = "code = ?";
        // Define the arguments for the placeholder
        String[] selectionArgs = { im };
        // Execute the delete operation safely
        deleteRecord(LIME.DB_TABLE_IM, selection, selectionArgs);


    }

    /**
     * Root set (imkeys) for the phonetic IM under the given keyboard type.
     *
     * <p>The phonetic table's stored {@code imkeys} meta is always the standard BPMF set (with
     * digit and symbol roots), but eten26 / hsu have a different, digit-free root set. Callers that
     * need the ACTIVE root set (e.g. composing-acceptance) must resolve by keyboard type — mirrors
     * the composing selector at keyToKeyName() and iOS {@code imKeysForTable}. Without this,
     * eten26/hsu would wrongly accept BPMF's digits / {@code ;} / {@code -} into composing.
     *
     * @param phoneticKeyboardType e.g. LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN26 / _HSU / _ETEN
     * @return ETEN26_KEY / HSU_KEY / ETEN_KEY, else BPMF_KEY
     */
    public String getPhoneticImKeys(String phoneticKeyboardType) {
        if (phoneticKeyboardType == null) return BPMF_KEY;
        if (phoneticKeyboardType.startsWith(LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN26)) return ETEN26_KEY;
        if (phoneticKeyboardType.startsWith(LIME.IM_PHONETIC_KEYBOARD_HSU)) return HSU_KEY;
        if (phoneticKeyboardType.equals(LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN)) return ETEN_KEY;
        return BPMF_KEY;
    }

    /**
     * Gets IM information for a specific field.
     *
     * <p>Retrieves configuration information stored in the imCode table for the
     * specified input method and field. Common fields include:
     * <ul>
     *   <li>name - Display name of the IM</li>
     *   <li>source - Source filename</li>
     *   <li>amount - Number of records</li>
     *   <li>import - Import date</li>
     *   <li>selkey - Selection keys</li>
     *   <li>endkey - End keys</li>
     *   <li>imkeys - Key mapping string</li>
     *   <li>imkeynames - Key name mapping string</li>
     *   <li>keyboard - Keyboard code</li>
     * </ul>
     * 
     * @param imCode The IM code (e.g., LIME.DB_TABLE_PHONETIC, LIME.DB_TABLE_DAYI)
     * @param field The field name to retrieve
     * @return The field value, or empty string if not found or database error
     */
    public String getImConfig(String imCode, String field) {
        //Jeremy '12,5,1 !checkDBConnection() when db is restoring or replaced.
        if (checkDBConnection()) return "";

        String imConfig = "";
        try {
            //String value = "";
            String selectString = "SELECT * FROM im WHERE code='" + imCode + "' AND title='" + field + "'";

            Cursor cursor = db.rawQuery(selectString, null);

            if (cursor != null) {
                if (cursor.getCount() > 0) {
                    cursor.moveToFirst();
                    //int descCol = cursor.getColumnIndex(LIME.DB_IM_COLUMN_DESC);
                    imConfig = getCursorString(cursor,LIME.DB_IM_COLUMN_DESC);
                }
                cursor.close();
            }

        } catch (Exception e) {
            Log.e(TAG, "Error in database operation", e);
        }
        return imConfig;
    }

    /**
     * Removes a specific IM information field.
     * 
     * <p>Deletes the specified field record from the imCode table for the given IM.
     * 
     * @param imCode The IM code
     * @param field The field name to remove
     */
    public void removeImConfig(String imCode, String field) {
        write(() -> removeImConfigNow(imCode, field));
    }

    private synchronized void removeImConfigNow(String imCode, String field) {
        if (DEBUG)
            Log.i(TAG, "removeImConfig()");
        if (checkDBConnection()) return;
        //Use parameterized query to prevent SQL injection
        deleteRecord(LIME.DB_TABLE_IM,
                LIME.DB_IM_COLUMN_CODE + " = ? AND " + LIME.DB_IM_COLUMN_TITLE + " = ?",
                new String[]{imCode, field});

    }


    /**
     * Sets IM information for a specific field.
     * 
     * <p>Stores or updates configuration information in the imCode table. If the
     * field already exists, it is removed and reinserted with the new value.
     * 
     * @param imCode The IM code (e.g., LIME.DB_TABLE_PHONETIC, LIME.DB_TABLE_DAYI)
     * @param field The field name to set
     * @param value The value to store
     */
    public void setImConfig(String imCode, String field, String value) {
        write(() -> setImConfigNow(imCode, field, value));
    }

    /** Only a table that lime-core made has such a version, because lime-core then trusts its content. */
    @VisibleForTesting
    public static String ownVersion(String text) {
        String own = text.trim();
        while (own.startsWith("lime-core-")) own = own.substring("lime-core-".length()).trim();
        return own;
    }

    private synchronized void setImConfigNow(String imCode, String field, String value) {
        //Jeremy '12,4,17 !checkDBConnection() when db is restoring or replaced.
        if (checkDBConnection()) return;

        // The user can save the page of a supplied table without a change.
        if ("version".equals(field) && value != null && !value.equals(getImConfig(imCode, field))) value = ownVersion(value);
        ContentValues cv = new ContentValues();
        cv.put("code", imCode);
        cv.put("title", field);
        cv.put(LIME.DB_IM_COLUMN_DESC, value);

        // remove existing record first, and then insert new value back
        removeImConfig(imCode, field);
        addRecord(LIME.DB_TABLE_IM,cv);

    }


    /**
     * Gets keyboard object information for a specific keyboard code.
     * 
     * <p>Retrieves keyboard configuration including layout definitions for
     * IM mode, English mode, symbol mode, etc. Special handling for "wb"
     * and "hs" keyboards which have hardcoded configurations.
     * 
     * @param keyboard The keyboard code (e.g., "lime", "limenum", "wb", "hs")
     * @return KeyboardObj with keyboard information, or null if not found or database error
     */
    public Keyboard getKeyboardConfig(String keyboard) {

        //Jeremy '12,5,1 !checkDBConnection() when db is restoring or replaced.
        if (checkDBConnection()) return null;

        if (keyboard == null || keyboard.isEmpty())
            return null;
        Keyboard kConfig = null;

        if (!keyboard.equals("wb") && !keyboard.equals("hs")) {
            try {
                Cursor cursor = queryWithPagination(LIME.DB_TABLE_KEYBOARD, FIELD_CODE + " = ?",
                        new String[]{keyboard}, null, 0, 0);
                if (cursor != null) {
                    if (cursor.moveToFirst()) {
                        kConfig = new Keyboard();
                        kConfig.setCode(getCursorString(cursor, LIME.DB_KEYBOARD_COLUMN_CODE));
                        kConfig.setName(getCursorString(cursor, LIME.DB_KEYBOARD_COLUMN_NAME));
                        kConfig.setDesc(getCursorString(cursor, LIME.DB_KEYBOARD_COLUMN_DESC));
                        kConfig.setType(getCursorString(cursor, LIME.DB_KEYBOARD_COLUMN_TYPE));
                        kConfig.setImage(getCursorString(cursor, LIME.DB_KEYBOARD_COLUMN_IMAGE));
                        kConfig.setImkb(getCursorString(cursor, LIME.DB_KEYBOARD_COLUMN_IMKB));
                        kConfig.setImshiftkb(getCursorString(cursor, LIME.DB_KEYBOARD_COLUMN_IMSHIFTKB));
                        kConfig.setEngkb(getCursorString(cursor, LIME.DB_KEYBOARD_COLUMN_ENGKB));
                        kConfig.setEngshiftkb(getCursorString(cursor, LIME.DB_KEYBOARD_COLUMN_ENGSHIFTKB));
                        kConfig.setSymbolkb(getCursorString(cursor, LIME.DB_KEYBOARD_COLUMN_SYMBOLKB));
                        kConfig.setSymbolshiftkb(getCursorString(cursor, LIME.DB_KEYBOARD_COLUMN_SYMBOLSHIFTKB));
                        kConfig.setDefaultkb(getCursorString(cursor, LIME.DB_KEYBOARD_COLUMN_DEFAULTKB));
                        kConfig.setDefaultshiftkb(getCursorString(cursor, LIME.DB_KEYBOARD_COLUMN_DEFAULTSHIFTKB));
                        kConfig.setExtendedkb(getCursorString(cursor, LIME.DB_KEYBOARD_COLUMN_EXTENDEDKB));
                        kConfig.setExtendedshiftkb(getCursorString(cursor, LIME.DB_KEYBOARD_COLUMN_EXTENDEDSHIFTKB));
                    }

                    cursor.close();
                }

            } catch (Exception e) {
                Log.e(TAG, "Error in database operation", e);
            }
        } else if (keyboard.equals("wb")) {
            //TODO: upgrade db to include these new keyboard info in keyboard table
            kConfig = new Keyboard();
            kConfig.setCode("wb");
            kConfig.setName("筆順五碼");
            kConfig.setDesc("筆順五碼輸入法鍵盤");
            kConfig.setType("phone");
            kConfig.setImage("wb_keyboard_preview");
            kConfig.setImkb("lime_wb");
            kConfig.setImshiftkb("lime_wb");
            kConfig.setEngkb("lime_abc");
            kConfig.setEngshiftkb("lime_abc_shift");
            kConfig.setSymbolkb("symbols");
            kConfig.setSymbolshiftkb("symbols_shift");
        } else {
            kConfig = new Keyboard();
            kConfig.setCode("hs");
            kConfig.setName("華象直覺");
            kConfig.setDesc("華象直覺輸入法鍵盤");
            kConfig.setType("phone");
            kConfig.setImage("hs_keyboard_preview");
            kConfig.setImkb("lime_hs");
            kConfig.setImshiftkb("lime_hs_shift");
            kConfig.setEngkb("lime_abc");
            kConfig.setEngshiftkb("lime_abc_shift");
            kConfig.setSymbolkb("symbols");
            kConfig.setSymbolshiftkb("symbols_shift");
        }

        return kConfig;
    }

    /**
     * Gets a specific field value from keyboard information.
     * 
     * @param keyboardCode The keyboard code
     * @param field The field name to retrieve (e.g., "name", LIME.DB_IM_COLUMN_DESC, "imkb")
     * @return The field value, or null if not found or database error
     */
    public String getKeyboardInfo(String keyboardCode, String field) {
        if (DEBUG)
            Log.i(TAG, "getKeyboardInfo()");
        if (checkDBConnection()) return null;

        String info = null;

        Cursor cursor = db.query(LIME.DB_TABLE_KEYBOARD, null, FIELD_CODE + " = '" + keyboardCode + "'"
                , null, null, null, null, null);
        if (cursor != null) {
            if (cursor.moveToFirst()) {
                info = getCursorString(cursor, field);
            }
            cursor.close();
        }
        if (DEBUG)
            Log.i(TAG, "getKeyboardInfo() info = " + info);

        return info;
    }

    /**
     * Gets a list of all available keyboards.
     * 
     * <p>Retrieves all keyboard configurations from the database, sorted by name.
     * 
     * @return List of Keyboard objects, or null if database error
     */
    public List<Keyboard> getKeyboardConfigList() {

        //Jeremy '12,5,1 !checkDBConnection() when db is restoring or replaced.
        if (checkDBConnection()) return null;


        List<Keyboard> result = new LinkedList<>();
        try {
            Cursor cursor = db.query(LIME.DB_TABLE_KEYBOARD, null, null, null, null, null, "name ASC", null);
            if (cursor != null) {
                if (cursor.moveToFirst()) {
                    do {
                        Keyboard kConfig = new Keyboard();
                        kConfig.setCode(getCursorString(cursor, LIME.DB_KEYBOARD_COLUMN_CODE));
                        kConfig.setName(getCursorString(cursor, LIME.DB_KEYBOARD_COLUMN_NAME));
                        kConfig.setDesc(getCursorString(cursor, LIME.DB_KEYBOARD_COLUMN_DESC));
                        kConfig.setType(getCursorString(cursor, LIME.DB_KEYBOARD_COLUMN_TYPE));
                        kConfig.setImage(getCursorString(cursor, LIME.DB_KEYBOARD_COLUMN_IMAGE));
                        kConfig.setImkb(getCursorString(cursor, LIME.DB_KEYBOARD_COLUMN_IMKB));
                        kConfig.setImshiftkb(getCursorString(cursor, LIME.DB_KEYBOARD_COLUMN_IMSHIFTKB));
                        kConfig.setEngkb(getCursorString(cursor, LIME.DB_KEYBOARD_COLUMN_ENGKB));
                        kConfig.setEngshiftkb(getCursorString(cursor, LIME.DB_KEYBOARD_COLUMN_ENGSHIFTKB));
                        kConfig.setSymbolkb(getCursorString(cursor, LIME.DB_KEYBOARD_COLUMN_SYMBOLKB));
                        kConfig.setSymbolshiftkb(getCursorString(cursor, LIME.DB_KEYBOARD_COLUMN_SYMBOLSHIFTKB));
                        kConfig.setDefaultkb(getCursorString(cursor, LIME.DB_KEYBOARD_COLUMN_DEFAULTKB));
                        kConfig.setDefaultshiftkb(getCursorString(cursor, LIME.DB_KEYBOARD_COLUMN_DEFAULTSHIFTKB));
                        kConfig.setExtendedkb(getCursorString(cursor, LIME.DB_KEYBOARD_COLUMN_EXTENDEDKB));
                        kConfig.setExtendedshiftkb(getCursorString(cursor, LIME.DB_KEYBOARD_COLUMN_EXTENDEDSHIFTKB));
                        result.add(kConfig);
                    } while (cursor.moveToNext());
                }

                cursor.close();
            }

        } catch (Exception e) {
            Log.e(TAG, "Error in database operation", e);
        }
        return result;
    }

    /**
     * Sets the keyboardCode assignment for an input method.
     * 
     * <p>Stores the keyboardCode configuration in the imCode table, associating a
     * keyboardCode code with the IM. This determines which keyboardCode layout
     * is used when the IM is active.
     * 
     * @param imCode The IM code
     * @param desc The keyboardCode description/name
     * @param keyboardCode The keyboardCode code
     */
    public void setIMConfigKeyboard(String imCode, String desc, String keyboardCode) {
        write(() -> setImConfigKeyboardNow(imCode, desc, keyboardCode));
    }

    private synchronized void setImConfigKeyboardNow(String imCode, String desc, String keyboardCode) {
        if (DEBUG)
            Log.i(TAG, "setIMKeyboard() imCode=" + imCode + " desc= " + desc + " keyboardCode= " + keyboardCode);
        if (checkDBConnection()) return;

        ContentValues cv = new ContentValues();
        cv.put(LIME.DB_IM_COLUMN_CODE, imCode);
        cv.put(LIME.DB_IM_COLUMN_TITLE, LIME.DB_KEYBOARD);
        cv.put(LIME.DB_IM_COLUMN_DESC, desc);
        cv.put(LIME.DB_IM_COLUMN_KEYBOARD, keyboardCode);

        removeImConfig(imCode, LIME.DB_KEYBOARD);

        //db.insert(LIME.DB_TABLE_IM, null, cv);
        addRecord(LIME.DB_TABLE_IM,cv);

        // The soft-keyboard startup path caches the IM -> keyboard assignment list.
        // Loading/enabling an IM can happen while LIMEService first focused an email/password
        // field, so the next normal text field must see this DB-side keyboard assignment change.
        if (mLIMEPref != null) {
            mLIMEPref.resetStartupConfigVersion();
        }

    }


    /**
     * Gets English word suggestions based on a prefix.
     * 
     * <p>This method queries the dictionary table using FTS (Full-Text Search)
     * to find words that start with the given prefix. Results are limited
     * by the similar code candidates preference setting.
     * 
     * <p>Used for English prediction features in the IME.
     * 
     * @param word The word prefix to search for
     * @return List of suggested words, or null if database error
     */
    public List<String> getEnglishSuggestions(String word) {

        //Jeremy '12,5,1 checkDBConnection() when db is restoring or replaced.
        if (checkDBConnection()) return null;

        // Lazy guard: make sure the scored dictionary is present/current even in a session
        // that never opened settings.
        refreshDictionaryDataIfNeeded();

        List<String> result = new ArrayList<>();
        String prefix = (word == null) ? "" : word;
        String upper = prefixUpperBound(prefix);
        if (prefix.isEmpty() || upper == null) return result;

        try {
            int similarSize = mLIMEPref.getSimilarCodeCandidates();

            // Indexed prefix range scan (no FTS). Match Chinese IM ranking: learned score first.
            // Keeps the #103 exact-match filter (word <> prefix).
            String selectString =
                    "SELECT word FROM " + DICTIONARY_TABLE +
                    " WHERE word >= ? AND word < ? AND word <> ?" +
                    " ORDER BY score DESC, basescore DESC, word ASC LIMIT " + similarSize;

            Cursor cursor = db.rawQuery(selectString, new String[]{prefix, upper, prefix});
            if (cursor != null) {
                if (cursor.getCount() > 0) {
                    cursor.moveToFirst();
                    do {
                        String w = getCursorString(cursor, "word");
                        if (w != null && !w.isEmpty()) {
                            result.add(w);
                        }
                    } while (cursor.moveToNext());
                }
                cursor.close();
            }
        } catch (Exception e) {
            Log.e(TAG, "Error getting word list", e);
        }

        return result;
    }

    /** True if the dictionary has exactly this word. It is written in small letters there. */
    public boolean isEnglishWord(String word) {
        if (word == null || word.isEmpty() || checkDBConnection()) return false;
        try (Cursor cursor = db.rawQuery("SELECT 1 FROM " + DICTIONARY_TABLE + " WHERE word = ? LIMIT 1", new String[]{word})) {
            return cursor.moveToFirst();
        } catch (Exception e) {
            Log.e(TAG, "Error looking for an English word", e);
            return false;
        }
    }

    /**
     * Half-open upper bound for a prefix range scan: the prefix with its final code point
     * incremented ("sal" -> "sam"). If the prefix ends at the maximum code point, drop it
     * and increment the previous character (standard string-successor). Returns null when no
     * successor exists (empty prefix or all-max), in which case the caller skips the query.
     */
    private static String prefixUpperBound(String prefix) {
        if (prefix == null || prefix.isEmpty()) return null;
        char[] chars = prefix.toCharArray();
        for (int i = chars.length - 1; i >= 0; i--) {
            if (chars[i] != Character.MAX_VALUE) {
                char[] out = new char[i + 1];
                System.arraycopy(chars, 0, out, 0, i + 1);
                out[i] = (char) (chars[i] + 1);
                return new String(out);
            }
        }
        return null; // all characters at max — no successor
    }

    /**
     * Converts text to emoji suggestions.
     * 
     * <p>This method keeps the legacy public entry point while routing lookups
     * through lime-core.
     * 
     * @param source The source text to convert
     * @param emoji The emoji mode (e.g., LIME.EMOJI_EN for English emoji)
     * @return List of Mapping objects containing emoji suggestions
     */
    public List<Mapping> emojiConvert(String source, int emoji){
        if (emoji == LIME.EMOJI_EN) {
            return findEmojiForCandidate(source, EmojiLocale.EN, 8);
        }
        if (emoji == LIME.EMOJI_TW) {
            return findEmojiForCandidate(source, EmojiLocale.TW, 8);
        }
        return new LinkedList<>();
    }

    /** The emoji of the whole word come first, always. Those of its first character fill the rest. */
    public List<Mapping> findEmojiForCandidate(String candidate, EmojiLocale locale, int limit) {
        LimeEmoji core = coreEmoji();
        return core == null || candidate == null ? new LinkedList<>()
                : emojiMappings(candidate, core.candidates(candidate, limit > 0 ? limit : 8));
    }

    public List<Mapping> searchEmoji(String queryText, EmojiLocale locale, int limit) {
        LimeEmoji core = coreEmoji();
        return core == null || queryText == null ? new LinkedList<>()
                : emojiMappings(queryText, core.panel(queryText, limit > 0 ? limit : 8));
    }

    /** lime-core with the present uses, or null if it does not work. Then LIME shows no emoji. */
    private LimeEmoji coreEmoji() {
        LimeEmoji core = LimeEmoji.get(mContext);
        // Without the database, the search goes on with the uses that lime-core has.
        if (core == null || knownEmojiChanges == EMOJI_CHANGES.get() || checkDBConnection()) return core;
        synchronized (EMOJI_USES) {
            // A use that comes during this reading has a later number, so the next search reads again.
            int changes = EMOJI_CHANGES.get();
            if (knownEmojiChanges == changes) return core;
            List<String> emoji = new ArrayList<>();
            List<Long> times = new ArrayList<>();
            try (Cursor cursor = db.rawQuery("SELECT value, last_used FROM " + EMOJI_TABLE_USER
                    + " WHERE last_used IS NOT NULL AND value NOT LIKE '%' || char(10) || '%'", null)) {
                while (cursor.moveToNext()) {
                    emoji.add(cursor.getString(0));
                    times.add(cursor.getLong(1));
                }
            } catch (RuntimeException e) {
                // For example, an old database has no such table before the first use.
                Log.w(TAG, "No recent emoji", e);
            }
            long[] lastUsed = new long[times.size()];
            for (int i = 0; i < lastUsed.length; i++) lastUsed[i] = times.get(i);
            core.setUsed(emoji, lastUsed);
            knownEmojiChanges = changes;
        }
        return core;
    }

    /** For the fixed emoji of the panel, which do not come from a search */
    public static boolean canShowEmoji(String emoji) {
        return LimeEmoji.canShow(emoji);
    }

    private static List<Mapping> emojiMappings(String code, List<String> emoji) {
        List<Mapping> output = new LinkedList<>();
        for (String value : emoji) {
            Mapping mapping = new Mapping();
            mapping.setCode(code);
            mapping.setWord(value);
            mapping.setEmojiRecord();
            output.add(mapping);
        }
        return output;
    }

    public List<Mapping> loadRecentEmoji(int limit) {
        LimeEmoji core = coreEmoji();
        return core == null ? new LinkedList<>() : emojiMappings("", core.recent(limit > 0 ? limit : 32));
    }

    public List<List<String>> loadEmojiCategoryPages() {
        List<List<String>> pages = new ArrayList<>();
        LimeEmoji core = LimeEmoji.get(mContext);
        for (int group = 0; core != null && group < LimeEmoji.GROUPS; group++) pages.add(core.group(group));
        return pages;
    }

    public void recordEmojiUsage(String value, long timestampSeconds) {
        recordEmojiUsage(value, timestampSeconds, () -> { });
    }

    /** @param after runs after the write, on the same thread. Then the caches of the search are old. */
    public void recordEmojiUsage(String value, long timestampSeconds, Runnable after) {
        learnInOrder(() -> learnEmoji(value, timestampSeconds), after);
    }

    private void learnEmoji(String value, long timestampSeconds) {
        if (value == null || value.isEmpty() || checkDBConnection()) {
            return;
        }
        try {
            // The other tables are only for a return to LIME 6, which fills them itself.
            createEmojiUserTable(db);
            ContentValues cv = new ContentValues();
            cv.put("last_used", timestampSeconds);
            int updated = db.update(EMOJI_TABLE_USER, cv, "value=?", new String[]{value});
            if (updated > 0) {
                db.execSQL("UPDATE " + EMOJI_TABLE_USER + " SET use_count = use_count + 1 WHERE value = ?",
                        new Object[]{value});
                return;
            }
            cv.put("value", value);
            cv.put("use_count", 1);
            db.insertWithOnConflict(EMOJI_TABLE_USER, null, cv, SQLiteDatabase.CONFLICT_IGNORE);
        } catch (Exception e) {
            Log.e(TAG, "Error recording emoji usage", e);
        } finally {
            EMOJI_CHANGES.incrementAndGet();
        }
    }

    public int getEmojiUseCountForTest(String value) {
        if (checkDBConnection()) {
            return 0;
        }
        try (Cursor cursor = db.rawQuery("SELECT use_count FROM " + EMOJI_TABLE_USER + " WHERE value = ?", new String[]{value})) {
            if (cursor != null && cursor.moveToFirst()) {
                return cursor.getInt(0);
            }
        } catch (Exception e) {
            Log.e(TAG, "Error reading emoji use count", e);
        }
        return 0;
    }

    // ---------------------------------------------------------------------------------
    // Scored English dictionary (docs/ENG_AUTO_COMPLETION.md "Scored Dictionary (Android)")
    //
    // Replaces the legacy fts3(word) dictionary with a plain indexed scored table
    // dictionary(word, basescore, score). Self-versioned via im(code='dictionary',
    // title='version') — checked on every open in ensureCurrentDatabase(), NOT via
    // lime.db user_version (which stays 104).
    // ---------------------------------------------------------------------------------

    /**
     * Idempotent open-path dictionary check. Drops a legacy fts3 dictionary, creates the
     * scored table if missing/wrong-shape, then imports basescore from the bundled
     * R.raw.dictionary payload when the im version row is absent or stale. Gated on actual
     * schema state, never on user_version, so a restored DB that lies about its version is
     * still repaired.
     */
    private void refreshDictionaryDataIfNeeded() {
        if (checkDBConnection()) {
            return;
        }
        ensureDictionarySchema(db);
        if (isDictionaryDataCurrent()) {
            return;
        }

        // Only LIME 6 has this file. In LIME 7, the words are in the supplied lime.db, see FirstStart.
        int payload = mContext.getResources().getIdentifier("dictionary", "raw", mContext.getPackageName());
        if (payload == 0) return;
        File importFile = new File(mContext.getCacheDir(), "dictionary_import.db");
        try (InputStream inputStream = mContext.getResources().openRawResource(payload)) {
            LIMEUtilities.copyRAWFile(inputStream, importFile);
            if (!tableExists(importFile.getAbsolutePath(), DICTIONARY_PAYLOAD_TABLE)) {
                Log.w(TAG, "Bundled dictionary.db does not contain dictionary_data; keeping existing dictionary");
                return;
            }
            importDictionaryData(importFile);
        } catch (Exception e) {
            Log.e(TAG, "Error refreshing dictionary data", e);
        } finally {
            if (importFile.exists() && !importFile.delete()) {
                Log.w(TAG, "Failed to delete temporary dictionary import database");
            }
        }
    }

    /**
     * Ensure the scored dictionary table exists in the expected shape. Drops a legacy fts3
     * dictionary defensively (BEFORE create), creates the scored table + indexes when the
     * current object is missing or not the scored shape. The legacy fts3(word) table has no
     * score column, so this is a clean drop-and-rebuild (nothing to preserve).
     */
    private static void ensureDictionarySchema(SQLiteDatabase targetDb) {
        if (isLegacyFtsDictionary(targetDb)) {
            dropLegacyFtsDictionary(targetDb);
        }
        if (!isScoredDictionaryShape(targetDb)) {
            targetDb.execSQL("DROP TABLE IF EXISTS " + DICTIONARY_TABLE);
            targetDb.execSQL("CREATE TABLE IF NOT EXISTS " + DICTIONARY_TABLE + " (" +
                    "word TEXT PRIMARY KEY, " +
                    "basescore INTEGER NOT NULL DEFAULT 0, " +
                    "score INTEGER NOT NULL DEFAULT 0)");
        }
        targetDb.execSQL("CREATE INDEX IF NOT EXISTS dictionary_word_idx ON " + DICTIONARY_TABLE + "(word)");
        targetDb.execSQL("DROP INDEX IF EXISTS dictionary_rank_idx");
        targetDb.execSQL("CREATE INDEX IF NOT EXISTS dictionary_score_basescore_idx ON "
                + DICTIONARY_TABLE + "(score DESC, basescore DESC)");
    }

    /** True when a 'dictionary' object exists and is an FTS virtual table. */
    private static boolean isLegacyFtsDictionary(SQLiteDatabase targetDb) {
        try (Cursor cursor = targetDb.rawQuery(
                "SELECT sql FROM sqlite_master WHERE name=?", new String[]{DICTIONARY_TABLE})) {
            if (cursor != null && cursor.moveToFirst()) {
                String sql = cursor.getString(0);
                return sql != null && sql.toLowerCase(Locale.US).contains("virtual table")
                        && sql.toLowerCase(Locale.US).contains("using fts");
            }
        } catch (Exception e) {
            Log.e(TAG, "Error probing legacy fts dictionary", e);
        }
        return false;
    }

    /** True when 'dictionary' exists with both basescore and score columns. */
    private static boolean isScoredDictionaryShape(SQLiteDatabase targetDb) {
        boolean hasBase = false, hasScore = false;
        try (Cursor cursor = targetDb.rawQuery("PRAGMA table_info(" + DICTIONARY_TABLE + ")", null)) {
            if (cursor != null) {
                int nameIdx = cursor.getColumnIndex("name");
                while (cursor.moveToNext()) {
                    String col = nameIdx >= 0 ? cursor.getString(nameIdx) : null;
                    if ("basescore".equals(col)) hasBase = true;
                    else if ("score".equals(col)) hasScore = true;
                }
            }
        } catch (Exception e) {
            Log.e(TAG, "Error probing scored dictionary shape", e);
        }
        return hasBase && hasScore;
    }

    /**
     * Remove a legacy fts3 dictionary and its shadow tables. Tries a normal DROP first; if
     * SQLite rejects it because the saved DDL references an unavailable fts module (the #88
     * crash family), falls back to a narrow writable_schema cleanup of the dictionary object
     * and its shadow tables. Then bumps the schema version so the connection re-reads it.
     */
    private static void dropLegacyFtsDictionary(SQLiteDatabase targetDb) {
        try {
            targetDb.execSQL("DROP TABLE IF EXISTS " + DICTIONARY_TABLE);
        } catch (Exception dropEx) {
            Log.w(TAG, "Normal DROP of legacy fts dictionary failed; using writable_schema cleanup", dropEx);
            try {
                targetDb.execSQL("PRAGMA writable_schema=ON");
                targetDb.execSQL("DELETE FROM sqlite_master WHERE name='" + DICTIONARY_TABLE +
                        "' OR name LIKE 'dictionary\\_%' ESCAPE '\\'");
                targetDb.execSQL("PRAGMA writable_schema=OFF");
                targetDb.execSQL("PRAGMA schema_version=" + (getSchemaVersion(targetDb) + 1));
            } catch (Exception cleanupEx) {
                Log.e(TAG, "writable_schema cleanup of legacy fts dictionary failed", cleanupEx);
            }
        }
        // Android's fts3 DROP TABLE does not always cascade-drop the shadow tables, so drop
        // every remaining 'dictionary_%' SHADOW TABLE discovered from sqlite_master. Restrict
        // to type='table' so we never touch the scored table's own indexes (dictionary_word_idx
        // / dictionary_score_basescore_idx also match 'dictionary_%').
        for (String shadow : remainingDictionaryShadowTables(targetDb)) {
            try {
                targetDb.execSQL("DROP TABLE IF EXISTS " + shadow);
            } catch (Exception ignored) {
            }
        }
    }

    /** Names of remaining 'dictionary_%' shadow TABLES (excludes indexes). */
    private static java.util.List<String> remainingDictionaryShadowTables(SQLiteDatabase targetDb) {
        java.util.List<String> names = new java.util.ArrayList<>();
        try (Cursor cursor = targetDb.rawQuery(
                "SELECT name FROM sqlite_master WHERE type='table' "
                        + "AND name LIKE 'dictionary\\_%' ESCAPE '\\'", null)) {
            if (cursor != null) {
                while (cursor.moveToNext()) {
                    names.add(cursor.getString(0));
                }
            }
        } catch (Exception e) {
            Log.e(TAG, "Error listing dictionary shadow tables", e);
        }
        return names;
    }

    private static int getSchemaVersion(SQLiteDatabase targetDb) {
        try (Cursor cursor = targetDb.rawQuery("PRAGMA schema_version", null)) {
            return (cursor != null && cursor.moveToFirst()) ? cursor.getInt(0) : 0;
        } catch (Exception e) {
            return 0;
        }
    }

    /** True when the dictionary has rows and the stored im version row matches the constant. */
    private boolean isDictionaryDataCurrent() {
        if (!hasDictionaryRows(db)) {
            return false;
        }
        try (Cursor cursor = db.rawQuery(
                "SELECT desc FROM " + LIME.DB_TABLE_IM + " WHERE code=? AND title=?",
                new String[]{"dictionary", "version"})) {
            return cursor != null && cursor.moveToFirst()
                    && DICTIONARY_DATA_VERSION.equals(cursor.getString(0));
        } catch (Exception e) {
            Log.e(TAG, "Error checking dictionary data version", e);
            return false;
        }
    }

    private static boolean hasDictionaryRows(SQLiteDatabase targetDb) {
        try (Cursor cursor = targetDb.rawQuery("SELECT COUNT(*) FROM " + DICTIONARY_TABLE, null)) {
            return cursor != null && cursor.moveToFirst() && cursor.getInt(0) > 0;
        } catch (Exception e) {
            Log.e(TAG, "Error checking dictionary row count", e);
            return false;
        }
    }

    /**
     * Import basescore from the bundled dictionary.db payload. Upserts basescore for every
     * word while preserving any existing per-user score, then stamps the im version row.
     * Never clears existing data on a bad payload (guarded by the caller).
     */
    private void importDictionaryData(File importFile) {
        String attachedPath = quoteSqlString(importFile.getAbsolutePath());
        db.execSQL("ATTACH DATABASE " + attachedPath + " AS dict_src");
        try {
            db.beginTransaction();
            try {
                // API 21-compatible upsert: insert new words, then refresh basescore while
                // preserving each existing user score.
                db.execSQL("INSERT OR IGNORE INTO " + DICTIONARY_TABLE + " (word, basescore, score) " +
                        "SELECT word, basescore, 0 FROM dict_src." + DICTIONARY_PAYLOAD_TABLE + " " +
                        "WHERE 1");
                db.execSQL("UPDATE " + DICTIONARY_TABLE + " SET basescore = " +
                        "(SELECT basescore FROM dict_src." + DICTIONARY_PAYLOAD_TABLE +
                        " WHERE word = " + DICTIONARY_TABLE + ".word) " +
                        "WHERE word IN (SELECT word FROM dict_src." + DICTIONARY_PAYLOAD_TABLE + ")");
                db.execSQL("INSERT OR REPLACE INTO " + LIME.DB_TABLE_IM + " (code, title, desc) " +
                        "VALUES ('dictionary', 'version', '" + DICTIONARY_DATA_VERSION + "')");
                db.setTransactionSuccessful();
            } finally {
                db.endTransaction();
            }
        } finally {
            try {
                db.execSQL("DETACH DATABASE dict_src");
            } catch (Exception e) {
                Log.w(TAG, "Error detaching dictionary import database", e);
            }
        }
    }

    /**
     * Learn a picked English word by incrementing its score (+1). UPDATE-only: a picked word
     * is always already in the dictionary, so a missing row is a stale pick and is ignored.
     * Safe to call from any thread; guarded by checkDBConnection() like other writes. On the main
     * thread it does not wait for the write, see {@link #learnInOrder}.
     */
    public void recordEnglishUsage(String word) {
        learnInOrder(() -> learnEnglish(word), () -> { });
    }

    private synchronized void learnEnglish(String word) {
        if (word == null || word.trim().isEmpty()) return;
        if (checkDBConnection()) return;
        try {
            db.execSQL("UPDATE " + DICTIONARY_TABLE + " SET score = score + 1 WHERE word = ?",
                    new Object[]{word});
        } catch (Exception e) {
            Log.e(TAG, "Error recording English usage for: " + word, e);
        }
    }

    private static void createEmojiUserTable(SQLiteDatabase targetDb) {
        targetDb.execSQL("CREATE TABLE IF NOT EXISTS " + EMOJI_TABLE_USER + " (" +
                "value TEXT PRIMARY KEY REFERENCES " + EMOJI_TABLE_DATA + "(value), " +
                "last_used INTEGER, " +
                "use_count INTEGER NOT NULL DEFAULT 0)");
    }

    /**
     * LIME DB 105 goal 1: applies the standard-table {@code imkeys}/{@code imkeynames} defaults
     * for {@code table}, extracted from {@link #importTxtTable(String, LIMEProgressListener)}'s
     * finalize block so the same literal defaults back both the importer (called with the
     * shared static {@code db} field) and the restore-backfill ensure path
     * ({@link #ensureStandardIMKeyMetadata(SQLiteDatabase)}, called with an arbitrary
     * {@code SQLiteDatabase} handle — e.g. {@code onUpgrade}'s {@code dbin}).
     *
     * <p>Writes via the passed {@code db} handle ONLY — never {@code setImConfig}/{@code
     * addRecord}, which read the shared static {@code db} field. That field can be stale, null,
     * or not yet pointed at the connection being migrated while this runs from {@code
     * onUpgrade}'s {@code dbin} parameter during a version upgrade (the static field is only
     * assigned {@code this.getWritableDatabase()}'s result AFTER {@code onUpgrade} returns), so
     * using it here could silently write to the wrong connection or throw. This mirrors the
     * write-through-{@code targetDb} pattern already used by {@link #ensureCj4Schema}.
     *
     * <p>{@code array10}/{@code custom}/{@code pinyin}/imported-user tables are intentionally
     * excluded (no built-in key map) — the {@code else} branch is a no-op for any table not in
     * {@link #STANDARD_IM_TABLES}. Never overwrites an existing value: pass {@code
     * hasImkeys}/{@code hasImkeynames} = {@code true} for any title that must be left alone.
     */
    private void applyStandardIMKeyDefaults(SQLiteDatabase db, String table,
                                             boolean hasImkeys, boolean hasImkeynames) {
        String imkeysDefault;
        String imkeynamesDefault;
        if (table.equals(LIME.DB_TABLE_PHONETIC)) {
            imkeysDefault = BPMF_IMKEYS;
            imkeynamesDefault = BPMF_IMKEYNAMES;
        } else if (table.equals(LIME.DB_TABLE_ARRAY)) {
            imkeysDefault = ARRAY_IMKEYS;
            imkeynamesDefault = ARRAY_IMKEYNAMES;
        } else if (table.equals(LIME.DB_TABLE_CJ) || table.equals(LIME.DB_TABLE_CJ4)
                || table.equals(LIME.DB_TABLE_CJ5) || table.equals(LIME.DB_TABLE_ECJ)
                || table.equals(LIME.DB_TABLE_SCJ)) {
            // Cangjie family (倉頡) shares one canonical key layout (matches lime_cj.xml).
            imkeysDefault = CJ_KEY;
            imkeynamesDefault = CJ_CHAR;
        } else if (table.equals(LIME.DB_TABLE_DAYI)) {
            // Dayi (大易). Reuse DAYI_KEY/DAYI_CHAR (the same key→radical map the app already
            // uses to render dayi keynames).
            imkeysDefault = DAYI_KEY;
            imkeynamesDefault = DAYI_CHAR;
        } else if (table.equals(LIME.DB_TABLE_EZ)) {
            // EZ (輕鬆輸入法). Reuse EZ_KEY/EZ_CHAR (extracted from ez.limedb).
            imkeysDefault = EZ_KEY;
            imkeynamesDefault = EZ_CHAR;
        } else {
            return; // not a known standard table (array10/custom/pinyin/imported user tables)
        }
        if (!hasImkeys) {
            writeStandardIMKeyRow(db, table, "imkeys", imkeysDefault);
        }
        if (!hasImkeynames) {
            writeStandardIMKeyRow(db, table, "imkeynames", imkeynamesDefault);
        }
    }

    /**
     * Writes {@code value} into {@code im(code=table, title=title)}, deleting any existing row
     * for that title first (mirrors {@code setImConfig}'s delete-then-insert pattern so a stray
     * row left behind by an old import doesn't accumulate duplicates across repeated calls).
     * Uses the passed {@code db} handle directly — see {@link #applyStandardIMKeyDefaults} for
     * why this must not go through {@code setImConfig}/{@code addRecord}.
     */
    private static void writeStandardIMKeyRow(SQLiteDatabase db, String table, String title, String value) {
        db.delete(LIME.DB_TABLE_IM,
                LIME.DB_IM_COLUMN_CODE + " = ? AND " + LIME.DB_IM_COLUMN_TITLE + " = ?",
                new String[]{table, title});
        ContentValues cv = new ContentValues();
        cv.put(LIME.DB_IM_COLUMN_CODE, table);
        cv.put(LIME.DB_IM_COLUMN_TITLE, title);
        cv.put(LIME.DB_IM_COLUMN_DESC, value);
        db.insert(LIME.DB_TABLE_IM, null, cv);
    }

    /**
     * LIME DB 105 goal 1: backfills {@code imkeys}/{@code imkeynames} for every known standard
     * table ({@link #STANDARD_IM_TABLES}) that exists and has at least one mapping row, when the
     * {@code im} table is missing a non-empty row for that title. Never overwrites an existing
     * non-empty value — user-customised or imported values always win; this only fills the
     * empty/absent case. Writes via the passed {@code targetDb} handle only (see {@link
     * #applyStandardIMKeyDefaults}). Called from the every-load {@link #ensureCurrentDatabase()}
     * net and from the {@code oldVersion < 105} branch of {@link #onUpgrade}.
     */
    private void ensureStandardIMKeyMetadata(SQLiteDatabase targetDb) {
        for (String table : STANDARD_IM_TABLES) {
            ensureStandardIMKeyMetadata(targetDb, table);
        }
    }

    /**
     * Single-table variant of {@link #ensureStandardIMKeyMetadata(SQLiteDatabase)}, reused by
     * the public IM-load-time fallback ({@link #ensureStandardIMKeyMetadata(String)}), which
     * operates on the shared static {@code db} field and is safe to call outside {@link
     * #ensureCurrentDatabase()} (e.g. from a host-app export flow, LIME_DB_105.md).
     */
    private void ensureStandardIMKeyMetadata(SQLiteDatabase targetDb, String table) {
        if (!tableExists(targetDb, table)) return;
        if (!tableHasRows(targetDb, table)) return;
        boolean hasImkeys = hasNonEmptyImValue(targetDb, table, "imkeys");
        boolean hasImkeynames = hasNonEmptyImValue(targetDb, table, "imkeynames");
        if (hasImkeys && hasImkeynames) return;
        applyStandardIMKeyDefaults(targetDb, table, hasImkeys, hasImkeynames);
    }

    /**
     * LIME DB 105 IM-load-time fallback: backfills {@code imkeys}/{@code imkeynames} for a
     * single standard table, scoped to {@code table}. {@link #ensureCurrentDatabase()} only
     * runs at open/after restore/after factory reset, not mid-session, so a restore that
     * populates a table in an already-open, already-current database can be followed by an
     * export/render before the next {@code ensureCurrentDatabase()} — this call closes that
     * gap. Safe to call on every load: it is a no-op when the table already has metadata.
     * Host-app only by construction — never call this from the keyboard service hot path.
     * Mirrors iOS {@code LimeDB.ensureStandardIMKeyMetadata(forTable:)}.
     */
    public void ensureStandardIMKeyMetadata(String table) {
        write(() -> ensureStandardIMKeyMetadataNow(table));
    }

    private synchronized void ensureStandardIMKeyMetadataNow(String table) {
        if (checkDBConnection()) return;
        if (db == null || !db.isOpen()) return;
        ensureStandardIMKeyMetadata(db, table);
    }

    private static boolean tableHasRows(SQLiteDatabase targetDb, String tableName) {
        try (Cursor cursor = targetDb.rawQuery("SELECT COUNT(*) FROM " + tableName, null)) {
            return cursor != null && cursor.moveToFirst() && cursor.getInt(0) > 0;
        } catch (SQLiteException e) {
            Log.e(TAG, "tableHasRows(): error checking table " + tableName, e);
            return false;
        }
    }

    private static boolean hasNonEmptyImValue(SQLiteDatabase targetDb, String table, String title) {
        try (Cursor cursor = targetDb.rawQuery(
                "SELECT " + LIME.DB_IM_COLUMN_DESC + " FROM " + LIME.DB_TABLE_IM +
                        " WHERE " + LIME.DB_IM_COLUMN_CODE + " = ? AND " + LIME.DB_IM_COLUMN_TITLE + " = ?",
                new String[]{table, title})) {
            if (cursor != null && cursor.moveToFirst()) {
                String value = cursor.getString(0);
                return value != null && !value.isEmpty();
            }
            return false;
        } catch (SQLiteException e) {
            Log.e(TAG, "hasNonEmptyImValue(): error checking im." + title + " for " + table, e);
            return false;
        }
    }

    private static void ensureCj4Schema(SQLiteDatabase targetDb) {
        targetDb.execSQL("CREATE TABLE IF NOT EXISTS " + LIME.DB_TABLE_CJ4 + " (" +
                "_id INTEGER primary key autoincrement, " +
                "code text, " +
                "code3r text, " +
                "word text, " +
                "related text, " +
                "score integer, " +
                "'basescore' type integer)");
        targetDb.execSQL("CREATE INDEX IF NOT EXISTS cj4_idx_code ON " + LIME.DB_TABLE_CJ4 + " (code)");
        targetDb.delete(LIME.DB_TABLE_KEYBOARD, LIME.DB_KEYBOARD_COLUMN_CODE + " = ?", new String[]{LIME.DB_TABLE_CJ4});
    }

    /**
     * feat#159: tricode.limedb ships only a `custom` mapping table (LIMEDB_SPEC.md), so the
     * `tricode` table itself is never created by import. Create it here, idempotently, so
     * existing installs also get it.
     */
    private static void ensureTricodeSchema(SQLiteDatabase targetDb) {
        targetDb.execSQL("CREATE TABLE IF NOT EXISTS " + LIME.DB_TABLE_TRICODE + " (" +
                "_id INTEGER primary key autoincrement, " +
                "code text, " +
                "code3r text, " +
                "word text, " +
                "related text, " +
                "score integer, " +
                "'basescore' type integer)");
        targetDb.execSQL("CREATE INDEX IF NOT EXISTS tricode_idx_code ON " + LIME.DB_TABLE_TRICODE + " (code)");
    }

    /**
     * feat#N02: seed the computer-numpad keyboard into the global keyboard list if absent,
     * so every IM's keyboard picker can choose it (it loads the computer_simple layout —
     * phone_simple with 7 8 9 on top). Mirrors phonenum exactly except imkb points at
     * computer_simple. Insert-if-absent only: this method is the sole writer of the
     * computernum row, so a present row is by definition correct and is left untouched
     * (a user-chosen assignment is never overwritten). Mirrors iOS ensureComputerNumKeyboard.
     */
    private static void ensureComputerNumKeyboard(SQLiteDatabase targetDb) {
        try (Cursor cursor = targetDb.query(LIME.DB_TABLE_KEYBOARD,
                new String[]{LIME.DB_KEYBOARD_COLUMN_CODE},
                LIME.DB_KEYBOARD_COLUMN_CODE + " = ?", new String[]{"computernum"},
                null, null, null, "1")) {
            if (cursor != null && cursor.moveToFirst()) {
                return;
            }
        }
        ContentValues cv = new ContentValues();
        cv.put(LIME.DB_KEYBOARD_COLUMN_CODE, "computernum");
        cv.put(LIME.DB_KEYBOARD_COLUMN_NAME, "電腦數字");
        cv.put(LIME.DB_KEYBOARD_COLUMN_DESC, "電腦數字鍵盤");
        cv.put(LIME.DB_KEYBOARD_COLUMN_TYPE, "phone");
        cv.put(LIME.DB_KEYBOARD_COLUMN_IMAGE, "phone_simple_preview");
        cv.put(LIME.DB_KEYBOARD_COLUMN_IMKB, "computer_simple");
        cv.put(LIME.DB_KEYBOARD_COLUMN_IMSHIFTKB, "computer_simple");
        cv.put(LIME.DB_KEYBOARD_COLUMN_ENGKB, "lime");
        cv.put(LIME.DB_KEYBOARD_COLUMN_ENGSHIFTKB, "lime_shift");
        cv.put(LIME.DB_KEYBOARD_COLUMN_SYMBOLKB, "symbols");
        cv.put(LIME.DB_KEYBOARD_COLUMN_SYMBOLSHIFTKB, "symbols_shift");
        cv.put(LIME.DB_KEYBOARD_COLUMN_DISABLE, false);
        targetDb.insert(LIME.DB_TABLE_KEYBOARD, null, cv);
    }

    private static void ensureCangjieSemicolonKeyboards(SQLiteDatabase targetDb) {
        insertKeyboardIfAbsent(targetDb, "cj_semi", "倉頡分號", "倉頡分號鍵盤",
                "cj_keyboard_preview",
                "lime_cj_semi", "lime_cj_semi_shift",
                "lime", "lime_shift",
                "lime_cj_semi", "lime_cj_semi_shift",
                "lime_cj_number_semi", "lime_cj_number_semi_shift");
        insertKeyboardIfAbsent(targetDb, "cj_num_semi", "倉頡數字分號", "倉頡數字分號鍵盤",
                "cj_keyboard_preview",
                "lime_cj_number_semi", "lime_cj_number_semi_shift",
                "lime_number", "lime_number_shift",
                "lime_cj_number_semi", "lime_cj_number_semi_shift",
                "", "");
    }

    /**
     * feat#159: seed the limenumsym2 keyboard (三碼/tricode) into the global keyboard list if
     * absent. tricode.limedb never imports the keyboard table (LIMEDB_SPEC.md), so this seeds
     * it in code, mirroring ensureComputerNumKeyboard, so it also appears on existing installs.
     */
    private static void ensureLimeNumSym2Keyboard(SQLiteDatabase targetDb) {
        insertKeyboardIfAbsent(targetDb, "limenumsym2", "LIMENUMSYM2", "LIME+數字符號鍵盤2",
                "lime_number_symbol_keyboard_priview",
                "lime_num_sym2", "lime_num_sym2_shift",
                "lime_english_number", "lime_english_shift",
                "", "",
                "", "");
    }

    private static void insertKeyboardIfAbsent(SQLiteDatabase targetDb,
                                               String code,
                                               String name,
                                               String desc,
                                               String image,
                                               String imkb,
                                               String imshiftkb,
                                               String engkb,
                                               String engshiftkb,
                                               String defaultkb,
                                               String defaultshiftkb,
                                               String extendedkb,
                                               String extendedshiftkb) {
        try (Cursor cursor = targetDb.query(LIME.DB_TABLE_KEYBOARD,
                new String[]{LIME.DB_KEYBOARD_COLUMN_CODE},
                LIME.DB_KEYBOARD_COLUMN_CODE + " = ?", new String[]{code},
                null, null, null, "1")) {
            if (cursor != null && cursor.moveToFirst()) {
                return;
            }
        }
        ContentValues cv = new ContentValues();
        cv.put(LIME.DB_KEYBOARD_COLUMN_CODE, code);
        cv.put(LIME.DB_KEYBOARD_COLUMN_NAME, name);
        cv.put(LIME.DB_KEYBOARD_COLUMN_DESC, desc);
        cv.put(LIME.DB_KEYBOARD_COLUMN_TYPE, "phone");
        cv.put(LIME.DB_KEYBOARD_COLUMN_IMAGE, image);
        cv.put(LIME.DB_KEYBOARD_COLUMN_IMKB, imkb);
        cv.put(LIME.DB_KEYBOARD_COLUMN_IMSHIFTKB, imshiftkb);
        cv.put(LIME.DB_KEYBOARD_COLUMN_ENGKB, engkb);
        cv.put(LIME.DB_KEYBOARD_COLUMN_ENGSHIFTKB, engshiftkb);
        cv.put(LIME.DB_KEYBOARD_COLUMN_SYMBOLKB, "symbols");
        cv.put(LIME.DB_KEYBOARD_COLUMN_SYMBOLSHIFTKB, "symbols_shift");
        cv.put(LIME.DB_KEYBOARD_COLUMN_DEFAULTKB, defaultkb);
        cv.put(LIME.DB_KEYBOARD_COLUMN_DEFAULTSHIFTKB, defaultshiftkb);
        cv.put(LIME.DB_KEYBOARD_COLUMN_EXTENDEDKB, extendedkb);
        cv.put(LIME.DB_KEYBOARD_COLUMN_EXTENDEDSHIFTKB, extendedshiftkb);
        cv.put(LIME.DB_KEYBOARD_COLUMN_DISABLE, false);
        targetDb.insert(LIME.DB_TABLE_KEYBOARD, null, cv);
    }

    private static boolean tableExists(SQLiteDatabase targetDb, String tableName) {
        try (Cursor cursor = targetDb.rawQuery(
                "SELECT name FROM sqlite_master WHERE type IN ('table','virtual table') AND name=?",
                new String[]{tableName})) {
            return cursor != null && cursor.moveToFirst();
        }
    }

    private static boolean tableExists(String databasePath, String tableName) {
        SQLiteDatabase sourceDb = null;
        try {
            sourceDb = SQLiteDatabase.openDatabase(databasePath, null, SQLiteDatabase.OPEN_READONLY);
            return tableExists(sourceDb, tableName);
        } catch (Exception e) {
            Log.e(TAG, "Error checking attached emoji database table", e);
            return false;
        } finally {
            if (sourceDb != null) {
                sourceDb.close();
            }
        }
    }

    private static void dropEmojiFtsSchemaRows(SQLiteDatabase targetDb) {
        targetDb.execSQL("PRAGMA writable_schema=ON");
        try {
            targetDb.delete("sqlite_master",
                    "name = ? OR tbl_name = ? OR name LIKE ?",
                    new String[]{EMOJI_TABLE_FTS, EMOJI_TABLE_FTS, EMOJI_TABLE_FTS + "_%"});
            bumpSchemaVersion(targetDb);
        } finally {
            targetDb.execSQL("PRAGMA writable_schema=OFF");
        }
    }

    public static void sanitizeRestoredEmojiFts(File databaseFile) {
        try (SQLiteDatabase restoredDb = LimeDatabaseFile.open(databaseFile)) {
            removeEmojiFts5(restoredDb);
        }
    }

    /** Also a broken one, which SQLite cannot drop. @return false if there is none */
    static boolean removeEmojiFts5(SQLiteDatabase db) {
        try (Cursor cursor = db.rawQuery("SELECT sql FROM sqlite_master WHERE name = ?", new String[]{EMOJI_TABLE_FTS})) {
            if (!cursor.moveToFirst() || cursor.getString(0) == null
                    || !cursor.getString(0).toLowerCase(Locale.ROOT).contains("using fts5")) return false;
        }
        dropEmojiFtsSchemaRows(db);
        return true;
    }

    private static void bumpSchemaVersion(SQLiteDatabase targetDb) {
        int schemaVersion = 0;
        try (Cursor cursor = targetDb.rawQuery("PRAGMA schema_version", null)) {
            if (cursor != null && cursor.moveToFirst()) {
                schemaVersion = cursor.getInt(0);
            }
        }
        targetDb.execSQL("PRAGMA schema_version = " + (schemaVersion + 1));
    }

    private static boolean isSingleAsciiAlphabeticToken(String token) {
        if (token.length() != 1) {
            return false;
        }
        char value = token.charAt(0);
        return (value >= 'A' && value <= 'Z') || (value >= 'a' && value <= 'z');
    }

    private static String quoteSqlString(String value) {
        return "'" + value.replace("'", "''") + "'";
    }

    /**
     * Converts between Traditional and Simplified Chinese.
     * 
     * <p>lime-core converts whole words, the same on iOS.
     * 
     * @param input The Chinese text to convert
     * @param hanOption The conversion option (see LIME constants for options)
     * @return The converted text
     */
    public String hanConvert(String input, int hanOption) {
        return LimeText.convert(input, hanOption);
    }

    /**
     * A number for a word that a .cin or .lime file has without one: how often the language model has seen the character. A word of several
     * characters gets 1. Without a model, a character gets 0. Only the thread of an import calls it, and then {@link #closeScores}.
     */
    @WorkerThread
    public int getBaseScore(String input) {
        if (input == null || input.isEmpty()) return 0;
        if (input.codePointCount(0, input.length()) > 1) return 1;
        synchronized (scoresLock) {
            if (!scoresOpened && FirstStart.enabled) {
                scoresOpened = true; // Also after an error, because the next row would have the same one.
                try {
                    // The live database has no model before the first start.
                    scores = new LimeScores(SuppliedDatabase.file(mContext));
                } catch (IOException e) {
                    Log.e(TAG, "The import gets no scores of characters", e);
                }
            }
            return scores == null ? 0 : scores.score(input);
        }
    }

    /** At the end of an import. The scores need memory. */
    private void closeScores() {
        synchronized (scoresLock) {
            if (scores != null) scores.close();
            scores = null;
            scoresOpened = false;
        }
    }

    /**
     * Renames a table in the database.
     * 
     * <p>This method performs an ALTER TABLE RENAME operation. Use with caution
     * as it permanently changes the table name.
     * 
     * @param source The current table name
     * @param target The new table name
     */
    public void renameTableName(String source, String target) {
        write(() -> renameTableNow(source, target));
    }

    private void renameTableNow(String source, String target) {
        if (checkDBConnection()) return;

        try {
            //ALTER TABLE foo RENAME TO bar
            db.execSQL("ALTER TABLE " + source + " RENAME TO " + target);
        } catch (Exception e) {
            Log.e(TAG, "Error in database operation", e);
        }
    }


    
    /**
     * Exports records from a table to a text file.
     * 
     * <p>This method retrieves all records from the specified table and writes them
     * to a text file. The format depends on the table type:
     * <ul>
     *   <li><b>Regular mapping tables:</b> .lime format
     *     <ul>
     *       <li>Header lines with IM info (@format@, @version@, @cname@, @selkey@, @endkey@, @limeendkey@, @spacestyle@) if imConfig provided</li>
     *       <li>Data lines: code|word|score|basescore</li>
     *     </ul>
     *   </li>
   *   <li><b>Related table ({@link LIME#DB_TABLE_RELATED}):</b> .related format
   *     <ul>
   *       <li>Data lines: pword|cword|basescore|userscore</li>
   *       <li>Legacy format (backward compatible): pword+cword|basescore|userscore</li>
   *     </ul>
   *   </li>
     * </ul>
     * 
     * <p>The file is written in UTF-8 encoding. If the target file exists, it will be deleted first.
     * 
     * @param table The table name to export (must be valid, use {@link LIME#DB_TABLE_RELATED} for related phrases)
     * @param targetFile The target file to write to
     * @param imConfig List of Im objects containing IM configuration info (can be null, only used for regular tables)
     * @return true if export successful, false otherwise
     */
    public boolean exportTxtTable(String table, File targetFile, List<ImConfig> imConfig, LIMEProgressListener progressListener) {
        // The thread of the export reads the database only while this one waits for its end.
        return write(false, () -> exportText(table, targetFile, imConfig, progressListener));
    }

    private boolean exportText(String table, File targetFile, List<ImConfig> imConfig, LIMEProgressListener progressListener) {
        if (checkDBConnection()) return false;
        if (targetFile == null) {
            Log.e(TAG, "exportTxtTable(): targetFile is null");
            return false;
        }
        
        // Check if exporting related table
        boolean isRelatedTable = LIME.DB_TABLE_RELATED.equals(table);
        
        // For regular tables, validate table name
        if (!isRelatedTable && !isValidTableName(table)) {
            Log.e(TAG, "exportTxtTable(): Invalid table name: " + table);
            return false;
        }
        
        // Wait for any existing export thread to finish
        if (exportThread != null) {
            while (exportThread.isAlive()) {
                Log.d(TAG, "exportTxtTable(): waiting for last export thread to finish...");
                SystemClock.sleep(SLEEP_DELAY_100_MS);
            }
            exportThread = null;
        }
        
        // Reset progress
        progressPercentageDone = 0;
        progressStatus = "Preparing export...";
        final boolean[] exportSuccess = {false};
        
        // Create export thread
        exportThread = new Thread() {
            public void run() {
                try {
                    // Delete existing file if it exists
                    if (targetFile.exists() && !targetFile.delete()) {
                        Log.e(TAG, "exportTxtTable(): Error deleting existing file");
                        if (progressListener != null) {
                            progressListener.onError(-1, "Error deleting existing file");
                        }
                        return;
                    }
                    
                    // Write to file
                    Writer writer = new OutputStreamWriter(new FileOutputStream(targetFile), StandardCharsets.UTF_8);

                    try (BufferedWriter fout = new BufferedWriter(writer)) {
                        progressStatus = mContext.getString(R.string.l3_database_exporting);
                        if (isRelatedTable) {
                            // Export related table format: pword|cword|basescore|userscore
                            List<Related> relatedList = getRelated(null, 0, 0);
                            if (relatedList.isEmpty()) {
                                Log.w(TAG, "exportTxtTable(): No related records to export");
                                if (progressListener != null) {
                                    progressListener.onError(-1, "No related records to export");
                                }
                                return;
                            }

                            int totalRecords = relatedList.size();
                            int processedRecords = 0;
                            boolean useEscapedFormat = false;
                            for (Related w : relatedList) {
                                if (needsEscapedField(w.getPword(), "|", false)
                                        || needsEscapedField(w.getCword(), "|", false)) {
                                    useEscapedFormat = true;
                                    break;
                                }
                            }
                            if (useEscapedFormat) {
                                fout.write("@format@|lime-text-v2");
                                fout.newLine();
                            }
                            fout.write("%chardef begin");
                            fout.newLine();

                            // Write records
                            for (Related w : relatedList) {
                                if (threadAborted) break;
                                
                                // Skip records with null or empty pword/cword to match import validation
                                // Import requires both pword and cword to be non-empty (see importTxtTable line 3488)
                                if (w.getPword() == null || w.getCword() == null ||
                                        w.getPword().isEmpty() || w.getCword().isEmpty()) {
                                    Log.w(TAG,"Skipped record with pWord ="+w.getPword() + ", cWord= " + w.getCword() + ", base score= " + w.getBasescore() + ", user score= " + w.getUserscore() + ".");
                                    continue;
                                }
                                String pword = useEscapedFormat ? escapeField(w.getPword(), "|") : w.getPword();
                                String cword = useEscapedFormat ? escapeField(w.getCword(), "|") : w.getCword();
                                String s = pword + "|" + cword + "|" + w.getBasescore() + "|" + w.getUserscore();
                                fout.write(s);
                                fout.newLine();
                                
                                processedRecords++;
                                progressPercentageDone = (int) ((float) processedRecords / (float) totalRecords * 100);
                                progressStatus = mContext.getString(R.string.l3_database_exporting_records) + progressPercentageDone + "%";

                            }
                            fout.write("%chardef end");
                            fout.newLine();
                        } else {
                            // Export regular table format: code|word|score|basescore
                            List<Record> records = getRecordsInTableOrder(table);
                            if (records.isEmpty()) {
                                Log.w(TAG, "exportTxtTable(): No records to export");
                                if (progressListener != null) {
                                    progressListener.onError(-1, "No records to export");
                                }
                                return;
                            }

                            int totalRecords = records.size();
                            int processedRecords = 0;
                            boolean useEscapedFormat = false;
                            for (Record w : records) {
                                if (needsEscapedField(w.getCode(), "|", true)
                                        || needsEscapedField(w.getWord(), "|", false)) {
                                    useEscapedFormat = true;
                                    break;
                                }
                            }

                            // Write IM info headers if provided
                            if (imConfig != null && !imConfig.isEmpty()) {

                                String version = "";
                                String name = "";
                                String selkey = "";
                                String endkey = "";
                                String limeendkey = "";
                                String spacestyle = "";
                                String imkeys = "";
                                String imkeynames = "";
                                for (ImConfig i : imConfig) {
                                    if (threadAborted) break;

                                    if ("version".equals(i.getTitle())) version = i.getDesc();
                                    else if (LIME.IM_FULL_NAME.equals(i.getTitle()) || "name".equals(i.getTitle())) name = i.getDesc();
                                    else if (LIME.IM_SELKEY.equals(i.getTitle())) selkey = i.getDesc();
                                    else if (LIME.IM_ENDKEY.equals(i.getTitle())) endkey = i.getDesc();
                                    else if (LIME.IM_LIME_ENDKEY.equals(i.getTitle())) limeendkey = i.getDesc();
                                    else if (LIME.IM_SPACESTYLE.equals(i.getTitle())) spacestyle = i.getDesc();
                                    else if ("imkeys".equals(i.getTitle())) imkeys = i.getDesc();
                                    else if ("imkeynames".equals(i.getTitle())) imkeynames = i.getDesc();
                                }
                                if (needsEscapedField(version, "|", false)
                                        || needsEscapedField(name, "|", false)
                                        || needsEscapedField(selkey, "|", false)
                                        || needsEscapedField(endkey, "|", false)
                                        || needsEscapedField(limeendkey, "|", false)
                                        || needsEscapedField(spacestyle, "|", false)
                                        || needsEscapedField(imkeys, "|", false)
                                        || needsEscapedField(imkeynames, "|", false)) {
                                    useEscapedFormat = true;
                                }
                                if (useEscapedFormat) {
                                    fout.write("@format@|lime-text-v2");
                                    fout.newLine();
                                }
                                String exportVersion = !version.isEmpty() ? version : name;
                                if (!exportVersion.isEmpty()) {
                                    fout.write("@version@|" + (useEscapedFormat ? escapeField(exportVersion, "|") : exportVersion));
                                    fout.newLine();
                                }
                                if (!name.isEmpty()) {
                                    fout.write("@cname@|" + (useEscapedFormat ? escapeField(name, "|") : name));
                                    fout.newLine();
                                }
                                if (!selkey.isEmpty()) {
                                    fout.write("@selkey@|" + (useEscapedFormat ? escapeField(selkey, "|") : selkey));
                                    fout.newLine();
                                }
                                if (!endkey.isEmpty()) {
                                    fout.write("@endkey@|" + (useEscapedFormat ? escapeField(endkey, "|") : endkey));
                                    fout.newLine();
                                }
                                if (!limeendkey.isEmpty()) {
                                    fout.write("@limeendkey@|" + (useEscapedFormat ? escapeField(limeendkey, "|") : limeendkey));
                                    fout.newLine();
                                }
                                if (!spacestyle.isEmpty()) {
                                    fout.write("@spacestyle@|" + (useEscapedFormat ? escapeField(spacestyle, "|") : spacestyle));
                                    fout.newLine();
                                }
                                if (!imkeys.isEmpty()) {
                                    fout.write("@imkeys@|" + (useEscapedFormat ? escapeField(imkeys, "|") : imkeys));
                                    fout.newLine();
                                }
                                if (!imkeynames.isEmpty()) {
                                    fout.write("@imkeynames@|" + (useEscapedFormat ? escapeField(imkeynames, "|") : imkeynames));
                                    fout.newLine();
                                }
                            } else if (useEscapedFormat) {
                                fout.write("@format@|lime-text-v2");
                                fout.newLine();
                            }
                            fout.write("%chardef begin");
                            fout.newLine();

                            // Write records
                            for (Record w : records) {
                                if (threadAborted) break;
                                
                                if (w.getWord() == null || w.getWord().equals("null")) {
                                    Log.w(TAG,"Skipped record with code ="+w.getCode() + ", word= " + w.getWord() + ", base score= " + w.getBasescore() + ", user score= " + w.getScore() + ".");

                                    continue;
                                }
                                String code = useEscapedFormat ? escapeField(w.getCode(), "|") : w.getCode();
                                String word = useEscapedFormat ? escapeField(w.getWord(), "|") : w.getWord();
                                String s = code + "|" + word + "|" + w.getScore() + "|" + w.getBasescore();
                                fout.write(s);
                                fout.newLine();
                                
                                processedRecords++;
                                progressPercentageDone = (int) ((float) processedRecords / (float) totalRecords * 100);
                                progressStatus = mContext.getString(R.string.l3_database_exporting_records) + processedRecords + "/" + totalRecords;

                            }
                            fout.write("%chardef end");
                            fout.newLine();
                        }
                        
                        if (!threadAborted) {
                            exportSuccess[0] = true;
                            progressPercentageDone = 100;
                            progressStatus = mContext.getString(R.string.l3_database_exporting_complete);
                        }
                    }
                } catch (IOException | RuntimeException e) {
                    exportSuccess[0] = false; // The last rows go into the file only when it is closed.
                    Log.e(TAG, "exportTxtTable(): Error writing to file", e);
                    if (progressListener != null) {
                        progressListener.onError(-1, "Error writing to file");
                    }
                }
            }
        };
        
        // Create progress reporting thread
        Thread reportProgressThread = new Thread() {
            public void run() {
                if (progressListener == null) {
                    // If no progress listener, just wait for export thread to complete
                    while (exportThread.isAlive()) {
                        SystemClock.sleep(SLEEP_DELAY_100_MS);
                    }
                    return;
                }

                long interval = progressListener.progressInterval();
                while (exportThread.isAlive()) {
                    SystemClock.sleep(interval);
                    progressListener.onProgress(progressPercentageDone, 0, progressStatus);
                }
                progressPercentageDone = 100;
                progressListener.onPostExecute(exportSuccess[0], null, 0);
            }
        };
        
        // Start both threads
        threadAborted = false;
        exportThread.start();
        reportProgressThread.start();
        
        // Wait for threads to complete
        try {
            exportThread.join();
            reportProgressThread.join();
        } catch (InterruptedException e) {
            Log.e(TAG, "exportTxtTable(): Thread interrupted", e);
            return false;
        }

        // A file without words would look like a good one.
        if (!exportSuccess[0] && targetFile.exists() && !targetFile.delete()) {
            Log.w(TAG, "exportTxtTable(): the incomplete file is still there");
        }
        return exportSuccess[0];
    }
    
    // Keep backward compatibility with old method signature
    public boolean exportTxtTable(String table, File targetFile, List<ImConfig> imConfigInfo) {
        return exportTxtTable(table, targetFile, imConfigInfo, null);
    }

    /**
     * Inserts a record into the specified table using parameterized ContentValues.
     *
     * <p>This method uses parameterized input to prevent SQL injection.
     *
     * @param table The table name to insert into (must pass isValidTableName)
     * @param values The ContentValues representing column names and values
     * @return The row ID of the newly inserted row, or -1 if error
     */
    public long addRecord(String table, ContentValues values) {
        return write(-1L, () -> addRecordNow(table, values));
    }

    private long addRecordNow(String table, ContentValues values) {
        if (checkDBConnection()) return -1;
        if (!isValidTableName(table)) {
            Log.e(TAG, "addRecord(): Invalid table name: " + table);
            return -1;
        }
        try {
            long row = db.insert(table, null, values);
            return row;
        } catch (Exception e) {
            Log.e(TAG, "Error inserting record into table: " + table, e);
            return -1;
        }
    }


    /**
     * Deletes records from a table using parameterized queries.
     * 
     * <p>This method uses parameterized queries to prevent SQL injection.
     * The table name is validated against a whitelist.
     * 
     * @param table The table name (must be valid according to {@link #isValidTableName(String)})
     * @param whereClause The WHERE clause (e.g., "id = ?") with ? placeholders
     * @param whereArgs The arguments to replace ? placeholders in whereClause
     * @return The number of rows deleted, or -1 if error
     */
    public int deleteRecord(String table, String whereClause, String[] whereArgs) {
        return write(-1, () -> deleteRecordNow(table, whereClause, whereArgs));
    }

    private int deleteRecordNow(String table, String whereClause, String[] whereArgs) {
        if (checkDBConnection()) return -1;
        
        if (!isValidTableName(table)) {
            Log.e(TAG, "deleteRecord(): Invalid table name: " + table);
            return -1;
        }
        
        if (LIME.DB_TABLE_RELATED.equals(table)) run(beforePairWriteForTesting);
        try {
            return db.delete(table, whereClause, whereArgs);
        } catch (Exception e) {
            Log.e(TAG, "Error deleting record from table: " + table, e);
            return -1;
        }
    }




    /**
     * Updates records in a table using parameterized queries.
     * 
     * <p>This method uses parameterized queries to prevent SQL injection.
     * The table name is validated against a whitelist.
     * 
     * @param table The table name (must be valid according to {@link #isValidTableName(String)})
     * @param values The values to update
     * @param whereClause The WHERE clause (e.g., "id = ?") with ? placeholders
     * @param whereArgs The arguments to replace ? placeholders in whereClause
     * @return The number of rows updated, or -1 if error
     */
    public int updateRecord(String table, android.content.ContentValues values, String whereClause, String[] whereArgs) {
        return write(-1, () -> updateRecordNow(table, values, whereClause, whereArgs));
    }

    private int updateRecordNow(String table, ContentValues values, String whereClause, String[] whereArgs) {
        if (checkDBConnection()) return -1;
        
        if (!isValidTableName(table)) {
            Log.e(TAG, "updateRecord(): Invalid table name: " + table);
            return -1;
        }
        
        try {
            if (table.equals(LIME.DB_TABLE_PHONETIC) && values.containsKey(FIELD_CODE)) {
                // Input without tones is searched with this code.
                values = new ContentValues(values);
                values.put(FIELD_NO_TONE_CODE, values.getAsString(FIELD_CODE).replaceAll("[3467 ]", ""));
            }
            return db.update(table, values, whereClause, whereArgs);
        } catch (Exception e) {
            Log.e(TAG, "Error updating record in table: " + table, e);
            return -1;
        }
    }

    // ---------------------------------------------------------------- The pairs of the user

    private interface PairWork {
        void run(File live) throws LimeLd.Failure;
    }

    /**
     * lime-core has the pairs of the user: their uses in {@code ngram} and the decisions of the user in {@code pair_decision}. The table
     * {@code related} then has only what LIME 6 or an import wrote, and the first start brings it to lime-core.
     */
    public boolean keepsPairsInCore() {
        return givesNextWords() && !checkDBConnection() && FirstStart.canSearch(db);
    }

    /** The pairs that the user used or added. The largest number of uses is first. */
    private static List<LimePairs.Pair> pairsOfUser() {
        List<LimePairs.Pair> pairs = new ArrayList<>();
        for (LimePairs.Pair pair : allPairs()) if (pair.state != LimePairs.REMOVED) pairs.add(pair);
        Collections.sort(pairs, (one, other) -> Integer.compare(other.uses, one.uses));
        return pairs;
    }

    private static List<LimePairs.Pair> allPairs() {
        try {
            return LimePairs.list(new File(db.getPath()));
        } catch (LimeLd.Failure e) {
            Log.e(TAG, "The pairs of the user cannot be read", e);
            return Collections.emptyList();
        }
    }

    /** One page for the management. {@code start} is the start of the first text or of both texts, or empty. */
    private static List<Related> page(String start, int maximum, int offset) {
        String wanted = start == null ? "" : start.trim();
        List<Related> found = new ArrayList<>();
        for (LimePairs.Pair pair : pairsOfUser()) {
            if (!(pair.first + pair.second).startsWith(wanted)) continue;
            Related one = new Related();
            one.setId(found.size() + 1);
            one.setPword(pair.first);
            one.setCword(pair.second);
            one.setUserscore(pair.uses);
            one.setBasescore(pair.uses); // the number that the page shows
            found.add(one);
        }
        return maximum <= 0 ? found : found.subList(Math.min(offset, found.size()), Math.min(offset + maximum, found.size()));
    }

    /** The user adds a pair. It is in the next words also without a use. */
    public boolean addPair(String first, String second) {
        return changePair(live -> LimePairs.allow(live, first, second, true));
    }

    /** The user deletes a pair, also one of the language model. */
    public boolean removePair(String first, String second) {
        return changePair(live -> LimePairs.remove(live, first, second));
    }

    /** The user corrects a pair: the new one gets its uses, and the old one is deleted. */
    public boolean movePair(String oldFirst, String oldSecond, String first, String second) {
        return changePair(live -> LimeLearn.move(live, "", oldFirst, oldSecond, first, second));
    }

    private boolean changePair(PairWork work) {
        return write(false, () -> {
            if (checkDBConnection()) return false;
            try {
                work.run(new File(db.getPath()));
                return true;
            } catch (LimeLd.Failure e) {
                Log.e(TAG, "The pair is not changed", e);
                return false;
            }
        }, Change.NONE);
    }

    /** What the user deleted. An import of a file with such a pair brings it back, see {@link #keepIfInTable}. */
    private List<LimePairs.Pair> removedPairs() {
        List<LimePairs.Pair> removed = new ArrayList<>();
        if (keepsPairsInCore()) for (LimePairs.Pair pair : allPairs()) if (pair.state == LimePairs.REMOVED) removed.add(pair);
        return removed;
    }

    private static void keepIfInTable(List<LimePairs.Pair> pairs, List<LimePairs.Pair> found, String table) {
        for (LimePairs.Pair pair : pairs) {
            try (Cursor row = db.rawQuery("SELECT 1 FROM " + table + " WHERE pword=? AND cword=? LIMIT 1", new String[]{pair.first, pair.second})) {
                if (row.moveToFirst()) found.add(pair);
            }
        }
    }

    private void allow(List<LimePairs.Pair> pairs) {
        for (LimePairs.Pair pair : pairs) changePair(live -> LimePairs.allow(live, pair.first, pair.second, false));
    }

    /** The number of uses, or 0. lime-core has no function for one pair, and its complete list is too long for each commit. */
    private static int usesOf(String first, String second) {
        try (Cursor row = db.rawQuery("SELECT userscore FROM ngram WHERE context=? AND word=?", new String[]{first, second})) {
            return row.moveToFirst() ? row.getInt(0) : 0;
        }
    }

    /** Only the desktop programs use these tables of the common schema. The file of DIME has them in {@code im} too. */
    static final Set<String> DESKTOP_TABLES = Collections.unmodifiableSet(new HashSet<>(Arrays.asList("array40", "array_ext_b", "array_ext_cd",
            "array_ext_ej", "array_phrase", "array_shortcode", "array_special", "phonetic_symbol")));

    /**
     * Gets IM records filtered by code and/or configEntry. Without a code, the {@link #DESKTOP_TABLES} are not in the list, because
     * they are no input methods. Their rows stay in the file.
     * 
     * <p>Retrieves IM information records matching the specified code and configEntry.
     * Either parameter can be null/empty to match all values.
     * 
     * @param code The IM code to filter by, or null/empty for all
     * @param configEntry The IM configEntry to filter by, or null/empty for all
     * @return List of Im objects, or empty list if database error
     */
    public List<ImConfig> getImConfigList(String code, String configEntry) {

        List<ImConfig> result = new ArrayList<>();
        if (checkDBConnection()) return result;

        StringBuilder queryBuilder = new StringBuilder();
        if (code != null && code.length() > 1) {
            queryBuilder.append(LIME.DB_IM_COLUMN_CODE).append("='").append(code).append("'");
        }
        if (configEntry != null && configEntry.length() > 1) {
            if (queryBuilder.length() > 0) {
                queryBuilder.append(" AND ");
            }
            queryBuilder.append(" ").append(LIME.DB_IM_COLUMN_TITLE).append("='").append(configEntry).append("'");
        }
        String query = queryBuilder.length() > 0 ? queryBuilder.toString() : null;

        Cursor cursor = db.query(LIME.DB_TABLE_IM,
                null, query,
                null, null, null, LIME.DB_IM_COLUMN_DESC + " ASC");
        if (cursor != null) {
            cursor.moveToFirst();
            while (!cursor.isAfterLast()) {
                //result.add(ImConfig.get(cursor));
                ImConfig record = getImConfigFromCursor(cursor);
                cursor.moveToNext();
                if ((code == null || code.length() <= 1) && DESKTOP_TABLES.contains(record.getCode())) continue;
                result.add(record);
            }
            cursor.close();
        }
        appendLegacyFullNameConfigs(result, code, configEntry);
        applyFullNameFallbacks(result, configEntry);
        return result;
    }

    private ImConfig getImConfigFromCursor(Cursor cursor) {
        ImConfig record = new ImConfig();
        record.setId(getCursorInt(cursor, LIME.DB_IM_COLUMN_ID));
        record.setCode(getCursorString(cursor, LIME.DB_IM_COLUMN_CODE));
        record.setTitle(getCursorString(cursor, LIME.DB_IM_COLUMN_TITLE));
        record.setDesc(getCursorString(cursor, LIME.DB_IM_COLUMN_DESC));
        record.setKeyboard(getCursorString(cursor, LIME.DB_IM_COLUMN_KEYBOARD));
        String disableStr = getCursorString(cursor, LIME.DB_IM_COLUMN_DISABLE);
        record.setDisable(Boolean.parseBoolean(disableStr));
        record.setSelkey(getCursorString(cursor, LIME.DB_IM_COLUMN_SELKEY));
        record.setEndkey(getCursorString(cursor, LIME.DB_IM_COLUMN_ENDKEY));
        record.setSpacestyle(getCursorString(cursor, LIME.DB_IM_COLUMN_SPACESTYLE));
        return record;
    }

    private void appendLegacyFullNameConfigs(List<ImConfig> result, String code, String configEntry) {
        if (!LIME.IM_FULL_NAME.equals(configEntry)) return;

        Set<String> existingCodes = new HashSet<>();
        for (ImConfig record : result) {
            if (record != null && record.getCode() != null) {
                existingCodes.add(record.getCode());
            }
        }

        for (int i = 0; i < LIME.IM_CODES.length && i < LIME.IM_FULL_NAMES.length; i++) {
            String imCode = LIME.IM_CODES[i];
            if (code != null && code.length() > 1 && !imCode.equals(code)) continue;
            if (existingCodes.contains(imCode)) continue;
            ImConfig legacy = getFirstImConfigForCode(imCode);
            if (legacy == null) continue;
            legacy.setTitle(LIME.IM_FULL_NAME);
            legacy.setDesc(LIME.IM_FULL_NAMES[i]);
            result.add(legacy);
        }
    }

    private void applyFullNameFallbacks(List<ImConfig> result, String configEntry) {
        if (!LIME.IM_FULL_NAME.equals(configEntry)) return;
        for (ImConfig record : result) {
            if (record == null) continue;
            String desc = record.getDesc();
            if (desc == null || desc.isEmpty()) {
                record.setDesc(defaultImFullName(record.getCode(), record.getCode()));
            }
        }
    }

    private ImConfig getFirstImConfigForCode(String code) {
        Cursor cursor = db.query(LIME.DB_TABLE_IM, null,
                LIME.DB_IM_COLUMN_CODE + " = ?",
                new String[]{code}, null, null, LIME.DB_IM_COLUMN_ID + " ASC", "1");
        if (cursor == null) return null;
        try {
            if (!cursor.moveToFirst()) return null;
            return getImConfigFromCursor(cursor);
        } finally {
            cursor.close();
        }
    }

    /**
     * Get records from a table with optional filtering and pagination.
     * 
     * <p>This method supports two search modes:
     * <ul>
     *   <li>searchByCode=true: Searches by code prefix (code LIKE 'query%')</li>
     *   <li>searchByCode=false: Searches by word substring (word LIKE '%query%')</li>
     * </ul>
     * 
     * <p>Results can be limited and paginated using maximum and offset parameters.
     * 
     * @param code The table name to query
     * @param query The search query string, or null/empty for all records
     * @param searchByCode If true, search by code; if false, search by word
     * @param maximum Maximum number of records to return (0 for no limit)
     * @param offset Offset for pagination (0 for first page)
     * @return List of Record objects, or empty list if database error
     */
    public List<Record> getRecordList(String code, String query, boolean searchByCode, int maximum, int offset) {
        List<Record> result = new ArrayList<>();
        if (checkDBConnection()) return result;

        // Validate table name before using in query to prevent SQL injection
        if (!isValidTableName(code)) {
            Log.e(TAG, "getRecords(): Invalid table name: " + code);
            return result;
        }

        Cursor cursor;
        if (query != null && !query.isEmpty()) {
            if (searchByCode) {
                query = LIME.DB_COLUMN_CODE + " LIKE '" + query + "%' AND ifnull(" + LIME.DB_COLUMN_WORD + ", '') <> ''";
            } else {
                query = LIME.DB_COLUMN_WORD + " LIKE '%" + query + "%' AND ifnull(" + LIME.DB_COLUMN_WORD + ", '') <> ''";
            }
        } else {
            query = "ifnull(" + LIME.DB_COLUMN_WORD + ", '') <> ''";
        }

        String order;

        if (searchByCode) {
            order = LIME.DB_COLUMN_CODE + " ASC";
        } else {
            order = LIME.DB_COLUMN_WORD + " ASC";
        }

        if (maximum > 0) {
            order += " LIMIT " + maximum + " OFFSET " + offset;
        }


        cursor = db.query(code,
                columnsWithUses(code), query,
                null, null, null, order);

        cursor.moveToFirst();
        while (!cursor.isAfterLast()) {
            Record r = recordFromCursor(cursor);
            result.add(r);
            cursor.moveToNext();
        }
        cursor.close();

        return result;
    }

    /** All records for the text export. The order of rows with equal scores is the order of the candidates. */
    private List<Record> getRecordsInTableOrder(String table) {
        List<Record> result = new ArrayList<>();
        try (Cursor cursor = db.query(table, new String[]{table + ".*", LearnedWords.usesToKeep(db, table) + " AS " + FIELD_USES}, "ifnull(" + LIME.DB_COLUMN_WORD + ", '') <> ''",
                null, null, null, LIME.DB_COLUMN_ID + " ASC")) {
            while (cursor.moveToNext()) result.add(recordFromCursor(cursor));
        }
        return result;
    }

    /**
     * Gets a single record by ID.
     * 
     * @param code The table name
     * @param id The record ID (_id)
     * @return Record object, or null if not found or database error
     */
    public Record getRecord(String code, long id) {
        if (checkDBConnection()) return null;
        Record record = null;
        Cursor cursor;

        String query = LIME.DB_COLUMN_ID + " = '" + id + "' ";

        cursor = db.query(code,
                columnsWithUses(code), query,
                null, null, null, null);

        if (cursor != null && cursor.moveToFirst()) {
            record = recordFromCursor(cursor);
        }
        if (cursor != null) {
            cursor.close();
        }
        return record;
    }

    /**
     * Sets the keyboard assignment for an IM using a Keyboard object.
     * 
     * <p>This method stores the keyboard configuration in the im table,
     * replacing any existing keyboard assignment for the IM.
     *
     * <p>For 注音 it also stores the type that belongs to the layout, see {@link PhoneticKeyboardType}.
     *
     * @param imCode The IM imCode
     * @param keyboard The Keyboard object containing keyboard information
     */
    public void setImConfigKeyboard(String imCode, Keyboard keyboard) {
        if (checkDBConnection()) return;

        //removeImConfig(imCode, LIME.IM_KEYBOARD);
        setIMConfigKeyboard(imCode,keyboard.getDesc(), keyboard.getCode());
        if (LIME.DB_TABLE_PHONETIC.equals(imCode)) {
            String present = mLIMEPref.getPhoneticKeyboardType();
            setPhoneticKeyboardType(present, PhoneticKeyboardType.withLayout(present, keyboard.getCode()));
        }
        // Use ContentValues instead of raw SQL for better security
//        ContentValues cv = new ContentValues();
//        cv.put(LIME.DB_IM_COLUMN_CODE, imCode);
//        cv.put(LIME.DB_IM_COLUMN_TITLE, LIME.IM_KEYBOARD);
//        cv.put(LIME.DB_IM_COLUMN_DESC, keyboard.getDesc());
//        cv.put(LIME.DB_IM_COLUMN_KEYBOARD, keyboard.getCode());
//        cv.put(LIME.DB_IM_COLUMN_DISABLE, String.valueOf(false));
//        addRecord(LIME.DB_TABLE_IM, cv);

    }


    /**
     * Gets related phrase records for a given parent word.
     * 
     * <p>This method searches for related phrases where the parent word matches
     * the given pword. If pword length > 1, it also searches for phrases matching
     * the last character. Results are sorted by userscore and basescore descending.
     * 
     * <p>Supports pagination through maximum and offset parameters.
     * 
     * @param pword The parent word to search for
     * @param maximum Maximum number of records to return (0 for no limit)
     * @param offset Offset for pagination (0 for first page)
     * @return List of Related objects, or empty list if database error
     */
    public List<Related> getRelated(String pword, int maximum, int offset) {

        List<Related> result = new ArrayList<>();
        if (checkDBConnection()) return result;
        if (keepsPairsInCore()) return page(pword, maximum, offset);

        Cursor cursor;

        StringBuilder queryBuilder = new StringBuilder();
        List<String> queryArgs = new ArrayList<>();
        String cword = "";

        if (pword != null && pword.codePointCount(0, pword.length()) > 1) {
            String[] relatedWords = splitLeadingCodePoint(pword);
            pword = relatedWords[0];
            cword = relatedWords[1];
        }
        if (pword != null && !pword.isEmpty()) {
            queryBuilder.append(LIME.DB_RELATED_COLUMN_PWORD).append(" = ? AND ");
            queryArgs.add(pword);
        }
        if (!cword.isEmpty()) {
            queryBuilder.append(LIME.DB_RELATED_COLUMN_CWORD).append(" LIKE ? AND ");
            queryArgs.add(cword + "%");
        }

        queryBuilder.append("ifnull(").append(LIME.DB_RELATED_COLUMN_CWORD).append(", '') <> ''");
        String query = queryBuilder.toString();

        StringBuilder orderBuilder = new StringBuilder(LIME.DB_RELATED_COLUMN_USERSCORE);
        orderBuilder.append(" desc,").append(LIME.DB_RELATED_COLUMN_BASESCORE).append(" desc");

        if (maximum > 0) {
            orderBuilder.append(" LIMIT ").append(maximum).append(" OFFSET ").append(offset);
        }
        String order = orderBuilder.toString();

        cursor = db.query(LIME.DB_TABLE_RELATED,
                null, query,
                queryArgs.isEmpty() ? null : queryArgs.toArray(new String[0]),
                null, null, order);

        cursor.moveToFirst();
        while (!cursor.isAfterLast()) {
            //Related r = Related.get(cursor);
            Related record = new Related();
            // Use helper methods to safely get column values (validates column index >= 0)
            record.setId(getCursorInt(cursor, LIME.DB_RELATED_COLUMN_ID));
            record.setPword(getCursorString(cursor, LIME.DB_RELATED_COLUMN_PWORD));
            record.setCword(getCursorString(cursor, LIME.DB_RELATED_COLUMN_CWORD));
            record.setUserscore(getCursorInt(cursor, LIME.DB_RELATED_COLUMN_USERSCORE));
            record.setBasescore(getCursorInt(cursor, LIME.DB_RELATED_COLUMN_BASESCORE));
            result.add(record);
            cursor.moveToNext();
        }
        cursor.close();

        return result;
    }

    /** Searches related records for the management UI without changing runtime lookup semantics. */
    public List<Related> searchRelatedForManagement(String query, int maximum, int offset) {
        List<Related> result = new ArrayList<>();
        if (checkDBConnection()) return result;
        if (keepsPairsInCore()) return page(query, maximum, offset);

        String order = LIME.DB_RELATED_COLUMN_USERSCORE + " desc," +
                LIME.DB_RELATED_COLUMN_BASESCORE + " desc";
        if (maximum > 0) order += " LIMIT " + maximum + " OFFSET " + offset;

        try (Cursor cursor = db.query(LIME.DB_TABLE_RELATED, null,
                relatedManagementWhere(query), relatedManagementArgs(query),
                null, null, order)) {
            while (cursor.moveToNext()) {
                Related record = new Related();
                record.setId(getCursorInt(cursor, LIME.DB_RELATED_COLUMN_ID));
                record.setPword(getCursorString(cursor, LIME.DB_RELATED_COLUMN_PWORD));
                record.setCword(getCursorString(cursor, LIME.DB_RELATED_COLUMN_CWORD));
                record.setUserscore(getCursorInt(cursor, LIME.DB_RELATED_COLUMN_USERSCORE));
                record.setBasescore(getCursorInt(cursor, LIME.DB_RELATED_COLUMN_BASESCORE));
                result.add(record);
            }
        }
        return result;
    }

    public int countRelatedForManagement(String query) {
        if (checkDBConnection()) return 0;
        if (keepsPairsInCore()) return page(query, 0, 0).size();
        return countRecords(LIME.DB_TABLE_RELATED, relatedManagementWhere(query),
                relatedManagementArgs(query));
    }

    private String relatedManagementWhere(String query) {
        String base = "ifnull(" + LIME.DB_RELATED_COLUMN_CWORD + ", '') <> ''";
        if (query == null || query.trim().isEmpty()) return base;
        return base + " AND " + LIME.DB_RELATED_COLUMN_PWORD + " LIKE ? ESCAPE '\\'";
    }

    private String[] relatedManagementArgs(String query) {
        if (query == null || query.trim().isEmpty()) return null;
        String escaped = query.trim().replace("\\", "\\\\")
                .replace("%", "\\%")
                .replace("_", "\\_");
        return new String[]{escaped + "%"};
    }

//    /**
//     * Gets a single related phrase record by ID.
//     *
//     * @param id The record ID (_id)
//     * @return Related object, or null if not found or database error
//     */
//    public Related getRelated(long id) {
//        if (checkDBConnection()) return null;
//        Related record = null;
//        Cursor cursor;
//
//        String query = LIME.DB_RELATED_COLUMN_ID + " = '" + id + "' ";
//
//        cursor = db.query(LIME.DB_TABLE_RELATED,
//                null, query,
//                null, null, null, null);
//
//        if (cursor != null && cursor.moveToFirst()) {
//            //w = Related.get(cursor);
//            record = new Related();
//            // Use helper methods to safely get column values (validates column index >= 0)
//            record.setId(getCursorInt(cursor, LIME.DB_RELATED_COLUMN_ID));
//            record.setPword(getCursorString(cursor, LIME.DB_RELATED_COLUMN_PWORD));
//            record.setCword(getCursorString(cursor, LIME.DB_RELATED_COLUMN_CWORD));
//            record.setUserscore(getCursorInt(cursor, LIME.DB_RELATED_COLUMN_USERSCORE));
//            record.setBasescore(getCursorInt(cursor, LIME.DB_RELATED_COLUMN_BASESCORE));
//        }
//        if (cursor != null) {
//            cursor.close();
//        }
//
//        return record;
//    }




    /**
     * Holds the database connection to prevent concurrent access during maintenance.
     * 
     * <p>When the database is on hold, queries will show a toast message and wait
     * until the hold is released. This prevents corruption during operations like
     * file loading or backup/restore.
     * 
     * <p>Must be paired with {@link #unHoldDBConnection()} to release the hold.
     */
    public void holdDBConnection() {
        databaseOnHold = true;
        stopReads();
    }

    /**
     * Releases the database connection hold.
     * 
     * <p>Allows normal database operations to resume after maintenance is complete.
     */
    public void unHoldDBConnection() {
        databaseOnHold = false;
        LD_SEARCH.tableChanged();
    }

    /**
     * Checks if the database connection is currently on hold.
     * 
     * @return true if database is on hold (maintenance in progress), false otherwise
     */
    public boolean isDatabaseOnHold() {
        return databaseOnHold;
    }


    /**
     * Gets all records from a backup table.
     * 
     * <p>This method retrieves all records from a backup table (typically named
     * "{tableName}_user"). The backup table name must end with "_user" and the base
     * table name must be valid.
     * 
     * <p>This method is used when restoring user preferences from backup tables
     * during database import operations.
     * 
     * @param backupTableName The backup table name (must end with "_user", e.g., "cj_user")
     * @return Cursor with all records from the backup table, or null if invalid or error
     */
    public Cursor getBackupTableRecords(String backupTableName) {
        if (checkDBConnection()) return null;
        
        // Validate backup table name format
        if (backupTableName == null || !backupTableName.endsWith("_user")) {
            Log.e(TAG, "getBackupTableRecords(): Invalid backup table name format: " + backupTableName);
            return null;
        }
        
        // Extract base table name (remove "_user" suffix)
        String baseTableName = backupTableName.substring(0, backupTableName.length() - 5);
        
        // Validate base table name
        if (!isValidTableName(baseTableName)) {
            Log.e(TAG, "getBackupTableRecords(): Invalid base table name: " + baseTableName);
            return null;
        }
        
        try {
            // backupTableName is validated, safe to use in query
            return db.rawQuery("SELECT * FROM " + backupTableName, null);
        } catch (Exception e) {
            Log.e(TAG, "getBackupTableRecords(): Error querying backup table", e);
            return null;
        }
    }

    /**
     * Restores user-learned records from a backup table to the main table.
     * 
     * <p>All records of the backup table ("{tableName}_user") come back in one transaction, and then the
     * backup table is deleted. If that fails, the table and the backup are unchanged.
     *
     * @param table The base table name to restore records to (e.g., "cj", "phonetic")
     * @return The number of records restored, or 0 if no records to restore or error
     */
    public int restoreUserRecords(String table) {
        return write(0, () -> putLearnedWordsBack(table));
    }

    private int putLearnedWordsBack(String table) {
        if (checkDBConnection()) return 0;
        if (table == null || table.isEmpty() || !isValidTableName(table)) {
            Log.e(TAG, "restoreUserRecords(): Invalid table name: " + table);
            return 0;
        }
        db.beginTransaction();
        try {
            int count = LearnedWords.putBack(db, table);
            FirstStart.runAgain(db);
            db.setTransactionSuccessful();
            return count;
        } catch (RuntimeException e) {
            Log.e(TAG, "restoreUserRecords(): Error restoring user records of " + table, e);
            return 0;
        } finally {
            db.endTransaction();
        }
    }

//    /**
//     * Builds a parameterized WHERE clause from a map of conditions.
//     *
//     * <p>This helper method constructs a WHERE clause with "?" placeholders
//     * for parameterized queries, which helps prevent SQL injection.
//     *
//     * <p>Example:
//     * <pre>
//     * Map&lt;String, String&gt; conditions = new HashMap&lt;&gt;();
//     * conditions.put("code", "abc");
//     * conditions.put("score", "100");
//     * Pair&lt;String, String[]&gt; result = buildWhereClause(conditions);
//     * // result.first = "code = ? AND score = ?"
//     * // result.second = ["abc", "100"]
//     * </pre>
//     *
//     * @param conditions Map of column names to values
//     * @return Pair containing WHERE clause string and arguments array, or null if conditions is empty
//     */
//    private Pair<String, String[]> buildWhereClause(java.util.Map<String, String> conditions) {
//        if (conditions == null || conditions.isEmpty()) {
//            return null;
//        }
//
//        StringBuilder whereBuilder = new StringBuilder();
//        List<String> whereArgs = new ArrayList<>();
//
//        boolean first = true;
//        for (java.util.Map.Entry<String, String> entry : conditions.entrySet()) {
//            if (!first) {
//                whereBuilder.append(" AND ");
//            }
//            whereBuilder.append(entry.getKey()).append(" = ?");
//            whereArgs.add(entry.getValue());
//            first = false;
//        }
//
//        return new Pair<>(whereBuilder.toString(), whereArgs.toArray(new String[0]));
//    }

    /**
     * Executes a query with pagination support.
     * 
     * <p>This helper method provides a consistent way to query tables with
     * WHERE clauses, ordering, and pagination (limit/offset).
     * 
     * <p>Example:
     * <pre>
     * Cursor cursor = queryWithPagination("custom", 
     *     "code = ?", new String[]{"abc"}, 
     *     "score DESC", 10, 0);
     * </pre>
     * 
     * @param table The table name to query
     * @param whereClause Optional WHERE clause (null for all records)
     * @param whereArgs Optional WHERE arguments for parameterized queries
     * @param orderBy Optional ORDER BY clause (null for no ordering)
     * @param limit Maximum number of records to return (0 for no limit)
     * @param offset Number of records to skip (0 for no offset)
     * @return Cursor with query results, or null if error
     */
    public Cursor queryWithPagination(String table, String whereClause, String[] whereArgs, 
                                      String orderBy, int limit, int offset) {
        if (checkDBConnection()) return null;

        // Validate table name
        if (!isValidTableName(table)) {
            Log.e(TAG, "queryWithPagination(): Invalid table name: " + table);
            return null;
        }

        try {
            String limitClause = null;
            if (limit > 0) {
                limitClause = String.valueOf(limit);
                if (offset > 0) {
                    limitClause = offset + "," + limit;
                }
            }

            return db.query(table, null, whereClause, whereArgs, null, null, orderBy, limitClause);
        } catch (Exception e) {
            Log.e(TAG, "queryWithPagination(): Error executing query", e);
            return null;
        }
    }

    /**
     * Executes a raw SQL query.
     * 
     * <p>This method performs basic validation on SELECT queries to extract
     * and validate table names against the whitelist. However, for production
     * use, consider requiring table names as separate parameters for better
     * security.
     * 
     * <p><b>Warning:</b> Use with caution. While some validation is performed,
     * this method executes raw SQL which could be vulnerable to SQL injection
     * if not used carefully.
     * 
     * @param query The raw SQL query string to execute
     * @return Cursor with query results, or null if error or invalid table name
     */
    public Cursor rawQuery(String query) {
        if (checkDBConnection()) return null;
        
        // Basic validation: check if query contains potentially dangerous patterns
        if (query != null && query.toLowerCase().contains("select")) {
            // Extract table name from SELECT query for validation
            // Simple pattern: "select * from tablename" or "SELECT * FROM tablename"
            String lowerQuery = query.toLowerCase().trim();
            if (lowerQuery.startsWith("select")) {
                // Try to extract table name (simplified - may not catch all cases)
                // For production, consider more robust parsing or requiring table name as separate parameter
                String[] parts = query.split("(?i)\\s+from\\s+");
                if (parts.length > 1) {
                    String tablePart = parts[1].trim().split("\\s+")[0].trim();
                    // Remove any trailing characters like WHERE, etc.
                    tablePart = tablePart.split("\\s+")[0];
                    if (!isValidTableName(tablePart)) {
                        Log.e(TAG, "rawQuery(): Invalid table name in query: " + tablePart);
                        return null;
                    }
                }
            }
        }
        
        try {
            return db.rawQuery(query, null);
        } catch (Exception e) {
            Log.e(TAG, "Error executing raw query", e);
        }
        return null;
    }

//    public void execSQL(String insertsql) {
//        if (checkDBConnection()) return;
//        try {
//            db.execSQL(insertsql);
//        } catch (Exception e) {
//            Log.w(TAG, "Ignore all possible exceptions~");
//        }
//    }

    /**
     * Replaces the whole database with a restored file. The file is checked first and brought to the
     * present version. It must be in the folder of the database, and it is gone afterwards.
     *
     * @throws LimeFileException if the file cannot be used. The present database is then untouched. Only with
     *                           {@code error_restore_not_opened}, the new file is in place already.
     * @throws IOException if the file cannot be put in place. The present database is then still complete.
     */
    public void restoreFrom(File copy) throws IOException {
        if (android.os.Build.VERSION.SDK_INT <= android.os.Build.VERSION_CODES.N_MR1) {
            try {
                sanitizeRestoredEmojiFts(copy);
            } catch (RuntimeException e) {
                throw new LimeFileException(R.string.error_restore_file, "not a usable database", e);
            }
        }
        LimeDatabaseFile.prepareRestore(copy, DATABASE_VERSION, this::onUpgrade);
        if (FirstStart.enabled) FirstStart.prepareCopy(copy, mContext.getDatabasePath(LIME.DATABASE_NAME));
        replaceDatabase(live -> LimeDatabaseFile.replace(copy, live));
    }

    /**
     * Writes the database for a backup: the tables and all that the user learned. The supplied rows of the language model stay out, because
     * each LIME 7 has them, and {@link #runFirstStart} adds them after a restore. The user can type.
     *
     * @param target does not exist
     */
    public void writeBackup(File target) throws IOException {
        SQLiteDatabase present = checkDBConnection() ? null : db;
        if (!FirstStart.enabled || present == null || LimeDatabaseFile.columns(present, "ngram").isEmpty()) {
            whileClosed(live -> {
                try (FileInputStream input = new FileInputStream(live); FileOutputStream output = new FileOutputStream(target)) {
                    LimeDatabaseFile.copy(input, output);
                }
            });
            return;
        }
        waitForTextImport();
        File file = new File(target.getPath() + ".limedb");
        FILE_LOCK.readLock().lock(); // Nobody can replace the file.
        try {
            LimeCore.writePackage(mContext.getDatabasePath(LIME.DATABASE_NAME), null, file, null).orThrow();
            try (ZipFile zip = new ZipFile(file); InputStream input = zip.getInputStream(zip.getEntry("databases/" + LIME.DATABASE_NAME));
                 FileOutputStream output = new FileOutputStream(target)) {
                LimeDatabaseFile.copy(input, output);
            }
        } finally {
            FILE_LOCK.readLock().unlock();
            LimeDatabaseFile.delete(file);
        }
    }

    public interface FileWork {
        void run(File live) throws IOException;
    }

    /**
     * Runs the work while {@code lime.db} is closed. A write that has started ends first, and a later one waits. So no
     * learned word goes into the old file after the work. The database is open again afterwards in every case.
     */
    public void whileClosed(FileWork work) throws IOException {
        waitForTextImport();
        CLOSINGS.incrementAndGet(); // The first start then stops at once and lets the lock go.
        try {
            FILE_LOCK.writeLock().lock();
        } finally {
            CLOSINGS.decrementAndGet();
        }
        try {
            // The hold stays until the new file is open, so that the keyboard does not open it in between.
            boolean opened = false;
            holdDBConnection();
            try {
                LD_SEARCH.close();
                close();
                settle(mContext.getDatabasePath(LIME.DATABASE_NAME));
                work.run(mContext.getDatabasePath(LIME.DATABASE_NAME));
            } finally {
                try {
                    opened = openDBConnection(true);
                } finally {
                    unHoldDBConnection();
                }
            }
            if (!opened) throw new LimeFileException(R.string.error_restore_not_opened, "cannot open the new database");
        } finally {
            FILE_LOCK.writeLock().unlock();
        }
    }

    /**
     * For the emoji and English words that the user picks on the main thread. The keyboard does not wait, and the write waits as long as the file is in
     * use, so nothing is lost if that takes more than {@link #MAIN_THREAD_WAIT_SECONDS}. One thread keeps the order.
     */
    private void learnInOrder(Runnable work, Runnable after) {
        Runnable all = () -> {
            write(work, Change.NONE);
            after.run();
        };
        if (Looper.myLooper() == Looper.getMainLooper()) PICKS.execute(all);
        else all.run();
    }

    private void write(Runnable work) {
        write(work, Change.ROWS);
    }

    private void write(Runnable work, Change change) {
        write(null, () -> {
            work.run();
            return null;
        }, change);
    }

    private <T> T write(T otherwise, Supplier<T> work) {
        return write(otherwise, work, Change.ROWS);
    }

    /**
     * For all work that the end of the file would break, also for an export.
     *
     * @param otherwise the result if the main thread would have to wait too long
     */
    private <T> T write(T otherwise, Supplier<T> work, Change change) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            boolean locked = false;
            try {
                locked = FILE_LOCK.readLock().tryLock(MAIN_THREAD_WAIT_SECONDS, TimeUnit.SECONDS);
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
            }
            if (!locked) {
                Log.e(TAG, "write(): the database file is in use, nothing is written");
                return otherwise;
            }
        } else {
            FILE_LOCK.readLock().lock();
        }
        if (change == Change.ROWS) {
            LONG_WRITES.incrementAndGet();
            stopReads();
        }
        try {
            return work.get();
        } finally {
            if (change == Change.ROWS) LONG_WRITES.decrementAndGet();
            FILE_LOCK.readLock().unlock();
            if (change == Change.ROWS) LD_SEARCH.tableChanged();
            else LD_SEARCH.lookAgain();
        }
    }

    // ---------------------------------------------------------------- The search of LIME 7

    /**
     * For a query that must not wait for a restore, an import, an export or the like. Unlike {@link #checkDBConnection}, it
     * returns null at once, also if the work starts during the query.
     */
    private static <T> T readNow(BiFunction<SQLiteDatabase, CancellationSignal, T> query) {
        if (!FILE_LOCK.readLock().tryLock()) {
            Log.w(TAG, "readNow(): not possible now, the file is in use");
            return null;
        }
        CancellationSignal signal = new CancellationSignal();
        // Before the check, so that the work finds it if the check does not find the work.
        READS.add(signal);
        try {
            SQLiteDatabase present = db;
            if (databaseOnHold || LONG_WRITES.get() > 0 || present == null || !present.isOpen()) {
                Log.w(TAG, "readNow(): not possible now, hold " + databaseOnHold + ", writes " + LONG_WRITES.get());
                return null;
            }
            return query.apply(present, signal);
        } catch (OperationCanceledException e) {
            return null;
        } finally {
            READS.remove(signal);
            FILE_LOCK.readLock().unlock();
        }
    }

    private static void stopReads() {
        for (CancellationSignal signal : READS) signal.cancel();
    }

    /**
     * The search of lime-core, for each input method.
     *
     * @param build the setting 智慧組詞
     * @param turn  from {@link #newLdSearch}
     * @param getAllRecords for a longer list, and again for the same keys for a still longer one. A mark at the end says that there is more.
     * @return the results without the typed code. Null: there is none, or the database is not ready. Empty: a newer key is there, or the input
     * ended, so nobody needs a list.
     */
    public List<Mapping> searchLd(String typed, boolean softKeyboard, boolean build, boolean getAllRecords, int turn) {
        List<Mapping> found = resultsOfLimeCore(typed, softKeyboard, build, getAllRecords, turn);
        Mapping mark = found != null && found.isEmpty() ? null : fullWidthMark(typed);
        if (mark == null) return found;
        List<Mapping> list = found == null ? new LinkedList<>() : found;
        for (Mapping one : list) if (mark.getWord().equals(one.getWord())) return list;
        list.add(Math.min(3, list.size()), mark);
        return list;
    }

    /** ， or 。 for its key alone, if this key is no other key of the layout. */
    private Mapping fullWidthMark(String typed) {
        if (typed.length() != 1) return null;
        String key = preProcessingRemappingCode(typed);
        String word = key.equals(",") || key.equals("<") ? "，" : key.equals(".") || key.equals(">") ? "。" : null;
        if (word == null) return null;
        Mapping mark = new Mapping();
        mark.setCode(typed);
        mark.setWord(word);
        mark.setChinesePunctuationSymbolRecord();
        return mark;
    }

    private List<Mapping> resultsOfLimeCore(String typed, boolean softKeyboard, boolean build, boolean getAllRecords, int turn) {
        String table = tableName;
        int keyboard = keyboardOf(table, softKeyboard);
        isPhysicalKeyboardPressed = !softKeyboard;
        lastReading = null;
        if (!learnsWithLimeCore() || !isValidTableName(table) || Looper.myLooper() == Looper.getMainLooper()) return null;

        boolean phonetic = LIME.DB_TABLE_PHONETIC.equals(table);
        boolean sort = softKeyboard ? mLIMEPref.getSortSuggestions() : mLIMEPref.getPhysicalKeyboardSortSuggestions();
        LdSearch.Options options = new LdSearch.Options(table, keyboard, build, sort, mLIMEPref.getSimilarCodeCandidates() > 0);
        int most = !getAllRecords ? SHORT_LIST : typed.equals(longKeys) ? 4 * longMost : LONG_LIST;
        // With no similar codes, LIME picks the longest start from the complete list of rows.
        if (!build && mLIMEPref.getSimilarCodeCandidates() <= 0) most = 0;
        // Without 智慧組詞, LIME 6 searched 注音 without the spaces that say nothing.
        int[] places = !build && phonetic && keyboard != LimeLd.KEYS_HSU && keyboard != LimeLd.KEYS_ETEN26
                ? placesWithoutPickingSpace(typed) : null;
        String keys = typed;
        if (places != null) {
            StringBuilder said = new StringBuilder();
            for (int place : places) said.append(typed.charAt(place));
            keys = said.toString();
        }
        List<LimeLd.Found> list = LD_SEARCH.search(keys, options, turn, most);
        if (list == null) return null;
        if (list.isEmpty()) return Collections.emptyList();

        lastCode = typed;
        // A key of 許氏 and 倚天 26 keys has two meanings. The user sees the reading of one result.
        if (keyboard == LimeLd.KEYS_HSU || keyboard == LimeLd.KEYS_ETEN26) for (LimeLd.Found found : list) {
            if (!givesReading(found.flags, found.keys, found.code)) continue;
            lastReading = found.code + preProcessingRemappingCode(typed.substring(found.keys));
            break;
        }
        List<Mapping> result = new LinkedList<>();
        // Without 智慧組詞, lime-core gives rows of the table, and LIME lists them as LIME 6 did.
        int similar = build ? Integer.MAX_VALUE : mLIMEPref.getSimilarCodeCandidates(), similarShown = 0;
        int front = !build && similar > 0 && phonetic && keyboard != LimeLd.KEYS_HSU && keyboard != LimeLd.KEYS_ETEN26
                ? firstSyllableLength(preProcessingRemappingCode(keys)) : 0;
        boolean isCut = false;
        // With no similar codes and no row of the typed code, LIME 6 showed the rows of the longest start that has rows.
        int start = 0;
        if (!build && similar <= 0) for (LimeLd.Found found : list) {
            if (isRowOfLime6(table, found)) start = Math.max(start, found.keys);
        }
        for (LimeLd.Found found : list) {
            boolean unfinished = (found.flags & LimeLd.UNFINISHED) != 0;
            Mapping mapping = new Mapping();
            mapping.setWord(found.text);
            mapping.setCode(found.code);
            mapping.setCodeorig(typed);
            // A pick takes the typed keys up to its last one.
            mapping.setFound(places == null || found.keys == 0 ? found : found.taking(places[Math.min(found.keys, places.length) - 1] + 1));
            // One key of 快拼 is no reading. The learning then takes the first row of each character.
            int[] cuts = (found.flags & LimeLd.SHORT_CODE) != 0 ? new int[0] : found.cuts;
            // Without tones, an unfinished result has the complete code of its row. A prediction has more code than the user typed, and
            // its last cut has only the typed keys.
            boolean cutShort = cuts.length > 1 && Arrays.stream(cuts).sum() < found.code.length();
            mapping.setReadings(PhraseLearning.readings(found.text, found.code, cuts, phonetic, unfinished && (phonetic || cutShort)));
            if (found.keys == keys.length() && !unfinished) mapping.setExactMatchToCodeRecord();
            else mapping.setPartialMatchToCodeRecord();
            if (!build) {
                if (!isRowOfLime6(table, found)) continue;
                // The characters of the first syllable of 注音 do not count, as in LIME 6.
                boolean isFront = front > 0 && found.keys == front && front < keys.length()
                        && found.text.codePointCount(0, found.text.length()) == 1;
                if (mapping.isPartialMatchToCodeRecord()
                        && !(similar <= 0 ? start < keys.length() && found.keys == start : isFront || similarShown++ < similar)) {
                    isCut = true;
                    continue;
                }
            }
            result.add(mapping);
        }
        // In 注音, rows that take all keys can follow the similar codes.
        boolean hasMore = list.size() == most && (phonetic || !isCut);
        longKeys = getAllRecords && hasMore ? typed : "";
        longMost = most;
        if (hasMore) result.add(moreRecords());
        return result.isEmpty() ? null : result;
    }

    /** LIME 6 listed no word of white space, and in 行列 no word that is the name of its key. */
    private boolean isRowOfLime6(String table, LimeLd.Found found) {
        if (found.text.trim().isEmpty()) return false;
        return !(LIME.DB_TABLE_ARRAY.equals(table) && found.code.length() == 1 && found.text.equals(keyToKeyName(found.code, table, false)));
    }

    /**
     * The places of the typed keys without the spaces that say nothing, or null if each key says something. As LIME 6:
     * a space after a tone says nothing. After other keys it is the first tone if the table has such a reading and every
     * earlier syllable has a tone or a space. Otherwise it only starts a pick. 5 ul4 is 只要, so that space stays.
     */
    private int[] placesWithoutPickingSpace(String typed) {
        String standard = preProcessingRemappingCode(typed).toLowerCase(Locale.US);
        if (standard.indexOf(' ') < 0 || standard.length() != typed.length()) return null;
        int[] places = new int[standard.length()];
        int count = 0;
        StringBuilder kept = new StringBuilder();
        boolean tonesTyped = true;
        for (int at = 0, size; at < standard.length(); at += size) {
            size = firstSyllableLength(standard.substring(at));
            if (size == 0) {
                size = 1;
                if (standard.charAt(at) != ' ' || count == 0) {
                    places[count++] = at;
                    kept.append(standard.charAt(at));
                }
                continue;
            }
            String syllable = standard.substring(at, at + size);
            int taken = size;
            if (!syllable.endsWith(" ")) {
                tonesTyped &= size > 1 && "3467 ".indexOf(syllable.charAt(size - 1)) >= 0;
            } else {
                String keys = syllable.substring(0, size - 1), next = standard.substring(at + size).replaceAll("^ +", "");
                String joined = (keys + next).substring(0, firstSyllableLength(keys + next));
                boolean firstTone = joined.replaceAll("[3467 ]+$", "").length() > keys.length();
                if (!firstTone && tonesTyped) {
                    firstTone = count == 0 ? hasRow("SELECT 1 FROM phonetic WHERE code=? AND length(word)=1", keys)
                            : hasPhrase(kept + syllable, !next.isEmpty());
                }
                if (!firstTone) taken--;
            }
            for (int i = 0; i < taken; i++) places[count++] = at + i;
            kept.append(standard, at, at + taken);
        }
        return count == standard.length() ? null : Arrays.copyOf(places, count);
    }

    private boolean hasRow(String sql, String... arguments) {
        Boolean found = readNow((db, signal) -> {
            try (Cursor row = db.rawQuery(sql, arguments, signal)) {
                return row.moveToFirst();
            }
        });
        return found != null && found;
    }

    /** As {@code tonedPhrases} of LIME 6: is there a phrase for these keys that can use the tone at their end? */
    private boolean hasPhrase(String typed, boolean moreMayFollow) {
        StringBuilder conditions = new StringBuilder(), all = new StringBuilder();
        List<String> readings = new ArrayList<>(), codes = new ArrayList<>();
        for (String rest = typed; !rest.isEmpty(); ) {
            String syllable = rest.substring(0, firstSyllableLength(rest));
            if (syllable.isEmpty()) return false;
            rest = rest.substring(syllable.length());
            char tone = syllable.charAt(syllable.length() - 1);
            boolean toned = syllable.length() > 1 && "3467 ".indexOf(tone) >= 0;
            String keys = toned ? syllable.substring(0, syllable.length() - 1) : syllable;
            codes.add(all.append(keys).toString());
            if (!toned) continue;
            boolean anyTone = tone == '7' && codes.size() > 1;
            conditions.append(" AND (length(word)<").append(codes.size()).append(" OR substr(word,").append(codes.size())
                    .append(",1) IN (SELECT word FROM phonetic WHERE ").append(anyTone ? "code3r" : "code").append("=?))");
            readings.add(anyTone ? keys : syllable.trim());
        }
        int count = codes.size();
        if (count < 2 || readings.isEmpty()) return false;
        String plain = all.toString();
        StringBuilder clause = new StringBuilder("(code3r>=? AND code3r<? AND length(word)>=" + count + ")");
        List<String> arguments = new ArrayList<>();
        arguments.add(plain);
        arguments.add(plain.substring(0, plain.length() - 1) + (char) (plain.charAt(plain.length() - 1) + 1));
        for (int i = 2; i < count; i++) {
            clause.append(" OR (code3r=? AND length(word)=").append(i).append(")");
            arguments.add(codes.get(i - 1));
        }
        arguments.addAll(readings);
        arguments.add(plain);
        String sql = "SELECT length(word) FROM phonetic WHERE (" + clause + ")" + conditions + " ORDER BY length(word)>" + count
                + ", min(length(code3r)," + plain.length() + ") DESC, code3r=? DESC, _id LIMIT 1";
        Integer length = readNow((db, signal) -> {
            try (Cursor row = db.rawQuery(sql, arguments.toArray(new String[0]), signal)) {
                return row.moveToFirst() ? row.getInt(0) : 0;
            }
        });
        return length != null && length > 0 && (moreMayFollow || length == count);
    }

    /** The number of standard 注音 keys of the first syllable, with its tone: su3cl3 gives 3, sucl3 gives 2. */
    private static int firstSyllableLength(String keys) {
        int end = 0;
        for (String part : new String[]{"1qaz2wsxedcrfv5tgbyhn", "ujm", "8ik,9ol.0p;/-"}) {
            if (end < keys.length() && part.indexOf(keys.charAt(end)) >= 0) end++;
        }
        if (end > 0 && end < keys.length() && "3467 ".indexOf(keys.charAt(end)) >= 0) end++;
        return end;
    }

    /** The result can give the reading on the screen. A prediction has keys that the user did not type yet, so it gives none. */
    @VisibleForTesting
    static boolean givesReading(int flags, int keys, String code) {
        return (flags & LimeLd.UNFINISHED) == 0 || code.length() <= keys;
    }

    /** @return one of the keyboards of {@link LimeLd} */
    private int keyboardOf(String table, boolean softKeyboard) {
        if (LIME.DB_TABLE_PHONETIC.equals(table)) {
            String type = mLIMEPref.getPhoneticKeyboardType();
            if (type.equals(LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN)) return LimeLd.KEYS_ETEN;
            return twoMeaningsOf(type); // or the standard keyboard, which is 0
        }
        if (!softKeyboard) return LimeLd.KEYS_PLAIN;
        if (LIME.DB_TABLE_ARRAY.equals(table)) return LimeLd.KEYS_SYMBOLS;
        return LIME.DB_TABLE_DAYI.equals(table) || LIME.DB_TABLE_EZ.equals(table) ? LimeLd.KEYS_STANDARD : LimeLd.KEYS_PLAIN;
    }

    /** These typed keys are a code of the present table, or a longer code begins with them. It never waits. */
    public boolean beginsCode(String typed) {
        String table = tableName, keys = preProcessingRemappingCode(typed).toLowerCase(Locale.US);
        if (keys.isEmpty() || !isValidTableName(table)) return false;
        String next = keys.substring(0, keys.length() - 1) + (char) (keys.charAt(keys.length() - 1) + 1);
        Boolean found = readNow((db, signal) -> {
            try (Cursor row = db.rawQuery("SELECT 1 FROM " + table + " WHERE code>=? AND code<? LIMIT 1", new String[]{keys, next}, signal)) {
                return row.moveToFirst();
            }
        });
        return found == null || found;
    }

    @VisibleForTesting
    public boolean hasLdSession() {
        return LD_SEARCH.hasSession();
    }

    @VisibleForTesting
    public boolean hasLdQuick() {
        return LD_SEARCH.hasQuick();
    }

    /**
     * The words after a commit, of the language model and of the user. The table {@code related} gives only the pairs of the user.
     *
     * @param before the original text before the cursor. It ends with {@code word}. See {@link NextWords#textBefore}.
     * @param word   the last commit
     * @return null: use {@link #getRelatedPhrase}
     */
    @Nullable
    public List<Mapping> nextWords(String before, String word, boolean getAllRecords) {
        if (!givesNextWords() || Looper.myLooper() == Looper.getMainLooper()) return null;
        if (!mLIMEPref.getSimiliarEnable()) return new LinkedList<>();
        int limit = Integer.parseInt(getAllRecords ? FINAL_RESULT_LIMIT : INITIAL_RESULT_LIMIT);
        List<LimeNext.Word> found = LD_SEARCH.nextWords(before, word, limit);
        if (found == null) return null;
        List<Mapping> result = new LinkedList<>();
        for (LimeNext.Word one : found) {
            Mapping mapping = new Mapping();
            // A pick counts for the row of these two words, if there is one.
            mapping.setPword(NextWords.end(before, one.before));
            mapping.setWord(one.text);
            mapping.setCode("");
            mapping.setRelatedPhraseRecord();
            mapping.setOfUser((one.kind & (LimeNext.LEARNED | LimeNext.OWN)) != 0);
            mapping.setEnding((one.kind & LimeNext.COMPLETION) != 0 && (one.kind & LimeNext.FOLLOWING) == 0);
            result.add(mapping);
        }
        if (!getAllRecords && found.size() == limit) result.add(moreRecords());
        return result;
    }

    /** The last entry of a short list. The candidate view then asks for the complete one. */
    private static Mapping moreRecords() {
        Mapping more = new Mapping();
        more.setCode("has_more_records");
        more.setWord("...");
        more.setHasMoreRecordsMarkRecord();
        return more;
    }

    /** The words after a commit come from the language model, and not from the supplied rows of {@code related}. */
    public static boolean givesNextWords() {
        return nextOfCore && learnsWithLimeCore();
    }

    // ---------------------------------------------------------------- × and 記住新詞. LimeDB.swift has the same for iOS.

    /**
     * The user can remove only what this user learned or added: a pair of the user, or a phrase of 2 to 8 characters with a Chinese one
     * that neither the input table nor the language model has. A phrase that LIME only joins now is not yet one of the user. For a related
     * word, {@link #canRemove} must also say that the model does not supply the pair. See docs/CANDIDATE_REMOVE_EDIT.md.
     */
    public static boolean isRemovable(Mapping candidate) {
        if (candidate.isRelatedPhraseRecord()) return candidate.isOfUser() && candidate.getPword() != null && !candidate.getPword().isEmpty();
        LimeLd.Found found = candidate.getFound();
        return found != null && isPhrase(candidate.getWord())
                && (found.sources & LimeLd.LEARNED) != 0 && (found.sources & (LimeLd.TABLE | LimeLd.MODEL)) == 0;
    }

    /** A text that 記住新詞 can add: 2 to 8 characters with at least one Chinese character. */
    public static boolean isPhrase(String word) {
        int length = NextWords.length(word);
        return length >= 2 && length <= 8 && LimePhrases.hasChinese(word);
    }

    /** The candidate gets the × badge. It reads the database for a related word, so not in the main thread. */
    public boolean canRemove(Mapping candidate) {
        return isRemovable(candidate)
                && !(candidate.isRelatedPhraseRecord() && isSuppliedPair(candidate.getPword(), candidate.getWord()));
    }

    /**
     * The language model supplies this pair: a row of the second text after the first one, or one word of both. A use by the user does not
     * change that. True also if the database cannot be read now, so that no supplied pair is removed.
     * <p>
     * lime_next_words gives no source bit for the model, so this reads {@code ngram} itself, only here and without a change. A source bit
     * of lime-core should replace it.
     */
    private boolean isSuppliedPair(String first, String second) {
        Boolean supplied = readNow((db, signal) -> {
            try (Cursor row = db.rawQuery("SELECT 1 FROM ngram WHERE basescore IS NOT NULL AND ((context=? AND word=?)"
                    + " OR (context='' AND word=?)) LIMIT 1", new String[]{first, second, first + second}, signal)) {
                return row.moveToFirst();
            }
        });
        return supplied == null || supplied;
    }

    /** The language model has this phrase. A removed phrase is never a candidate, so nobody asks about one. Not in the main thread. */
    public boolean isModelPhrase(String word) {
        Boolean found = readNow((db, signal) -> {
            try (Cursor row = db.rawQuery("SELECT 1 FROM ngram WHERE context='' AND word=? AND basescore IS NOT NULL",
                    new String[]{word}, signal)) {
                return row.moveToFirst();
            }
        });
        return found != null && found;
    }

    // ---------------------------------------------------------------- 編輯字碼. LimeDB.swift has the same for iOS.

    /** The codes of this word in the present table, the most used one first. Not in the main thread. */
    public List<String> codes(String word) {
        LinkedHashSet<String> codes = new LinkedHashSet<>();
        List<Mapping> rows = getMappingByWord(word, tableName);
        // getCode() makes the code lower case.
        if (rows != null) for (Mapping row : rows) if (row.getCodeorig() != null && !row.getCodeorig().isEmpty()) codes.add(row.getCodeorig());
        return new ArrayList<>(codes);
    }

    /**
     * The keys of the present table, each as {key, name, cap}: the character of the code in the table, its name, and the key of the user's
     * keyboard. 注音 keys follow the layout of the user. A key of 許氏 and 倚天 26 has two or three meanings, so the user chooses the symbol
     * there, and the cap is "".
     */
    public List<String[]> codeKeys() {
        String table = tableName;
        switch (table) {
            case LIME.DB_TABLE_PHONETIC:
                return phoneticCodeKeys();
            case LIME.DB_TABLE_CJ: case LIME.DB_TABLE_CJ4: case LIME.DB_TABLE_CJ5: case LIME.DB_TABLE_SCJ: case LIME.DB_TABLE_ECJ:
                return codeKeyNames(CJ_KEY, CJ_CHAR);
            case LIME.DB_TABLE_DAYI: return codeKeyNames(DAYI_KEY, DAYI_CHAR);
            case LIME.DB_TABLE_ARRAY: return codeKeyNames(ARRAY_KEY, ARRAY_CHAR);
            case LIME.DB_TABLE_ARRAY10: return codeKeyNames("1234567890", "");
            case LIME.DB_TABLE_EZ: return codeKeyNames(EZ_KEY, EZ_CHAR);
            default: {
                String keys = getImConfig(table, "imkeys");
                if (keys == null || keys.isEmpty()) return codeKeyNames("abcdefghijklmnopqrstuvwxyz0123456789,./;'", "");
                String names = getImConfig(table, "imkeynames");
                return codeKeyNames(keys, names == null ? "" : names);
            }
        }
    }

    /** The table has the standard keys for each layout, and Space for the first tone. */
    private List<String[]> phoneticCodeKeys() {
        String layout = mLIMEPref.getPhoneticKeyboardType();
        List<String[]> keys = codeKeyNames(BPMF_KEY, BPMF_CHAR);
        boolean twoMeanings = twoMeaningsOf(layout) != 0;
        boolean eten = layout.equals(LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN);
        for (String[] key : keys) {
            if (twoMeanings) key[2] = "";
            else if (eten) {
                // The first 41 keys of 倚天 need no Shift.
                int typed = ETEN_KEY_REMAP.substring(0, 41).indexOf(key[0]);
                if (typed >= 0) key[2] = ETEN_KEY.substring(typed, typed + 1);
            }
        }
        keys.add(new String[]{" ", "ˉ", twoMeanings ? "" : "空白"});
        return keys;
    }

    /** Without one name for each key, a key shows itself. */
    private static List<String[]> codeKeyNames(String keys, String names) {
        String[] list = names.split("\\|");
        List<String[]> result = new ArrayList<>();
        for (int i = 0; i < keys.length(); i++) {
            String key = String.valueOf(keys.charAt(i));
            result.add(new String[]{key, list.length == keys.length() ? list[i] : key, key});
        }
        return result;
    }

    /**
     * Changes a row of the present table for the user, with the calls of the table editor of the app: {@code old} null adds one, and
     * {@code code} null removes one. The learned phrases stay as they are, and the picks of a changed row go with it. A new code also takes
     * back a removal of the word. False: the code did not change. Not in the main thread.
     */
    public boolean changeCode(String word, String old, String code) {
        String table = tableName;
        if (!isValidTableName(table) || word == null || word.isEmpty() || Objects.equals(old, code)) return false;
        if (code != null && (code.trim().isEmpty() || codes(word).contains(code) || !takeBackRemoval(word, code))) return false;
        String sameRow = FIELD_CODE + " = ? AND " + FIELD_WORD + " = ?";
        if (code == null) return deleteRecord(table, sameRow, new String[]{old, word}) > 0;
        ContentValues values = new ContentValues();
        values.put(FIELD_CODE, code);
        values.put(FIELD_WORD, word);
        if (old == null) {
            values.put(FIELD_SCORE, 0);
            values.put(FIELD_BASESCORE, 0);
            if (table.equals(LIME.DB_TABLE_PHONETIC)) values.put(FIELD_NO_TONE_CODE, code.replaceAll("[3467 ]", ""));
            return addRecord(table, values) >= 0;
        }
        if (updateRecord(table, values, sameRow, new String[]{old, word}) <= 0) return false;
        // Until the first start is complete, the picks are in the row itself, and there is nothing to move.
        movePicks(table, old, word, code, word);
        return true;
    }

    /**
     * A new or changed code is a clear wish to have the word, so it takes back a removal of the user, with the call of 記住新詞. Only that
     * call does. False: the word stays removed.
     */
    private boolean takeBackRemoval(String word, String code) {
        if (checkDBConnection()) return false;
        if (!learnsWithLimeCore() || !FirstStart.canSearch(db)) return true; // Nothing can be removed yet.
        try (Cursor cursor = db.rawQuery("SELECT 1 FROM ngram WHERE customorder=-2 AND substr(context,1,1)='@' AND word=?",
                new String[]{word})) {
            if (!cursor.moveToFirst()) return true;
        }
        List<LimePhrases.Unit> units = new ArrayList<>();
        for (String character : LimePhrases.characters(word)) units.add(new LimePhrases.Unit("", character));
        units = new ArrayList<>(completeUnits(units));
        // lime-core needs a key for each Chinese character. One without a code in this table gets the code of the word.
        String own = code.replaceAll("\\s", "");
        for (int i = 0; i < units.size(); i++) {
            LimePhrases.Unit unit = units.get(i);
            if (unit.key.isEmpty() && LimePhrases.hasChinese(unit.character)) units.set(i, new LimePhrases.Unit(own, unit.character));
        }
        return remember(units);
    }

    /** ×: the phrase or the related word stays away until the user adds it. False: nothing changed. Not in the main thread. */
    public boolean removeLearned(Mapping candidate) {
        if (!canRemove(candidate)) return false;
        String table = tableName;
        return decide(live -> {
            if (candidate.isRelatedPhraseRecord()) LimePairs.remove(live, candidate.getPword(), candidate.getWord());
            else LimePhrases.block(candidate.getWord(), table, live);
        });
    }

    /** 記住新詞: the phrase is stronger than a learned one, and a removed phrase comes back. Not in the main thread. */
    public boolean remember(List<LimePhrases.Unit> units) {
        String table = tableName;
        return decide(live -> LimePhrases.add(units, table, live));
    }

    /** The user corrected a row of an input table, and its picks go with it. Until the first start is complete, they are in the row itself. */
    public boolean movePicks(String table, String oldCode, String oldWord, String code, String word) {
        return decide(live -> LimeLearn.move(live, table, oldCode, oldWord, code, word));
    }

    /** Writes a decision of the user at once, after the uses that wait. */
    private boolean decide(PairWork work) {
        if (!learnsWithLimeCore()) return false;
        LD_SEARCH.finishWriting();
        for (int attempt = 0; attempt < 3; attempt++) {
            // The first start can have the database for a moment.
            if (attempt > 0) SystemClock.sleep(300);
            Boolean done = write(null, () -> {
                if (checkDBConnection() || !FirstStart.canSearch(db)) return false;
                try {
                    work.run(new File(db.getPath()));
                    return true;
                } catch (LimeLd.Failure e) {
                    Log.w(TAG, "A decision of the user is not saved", e);
                    return e.code == LimeCore.DATABASE_BUSY ? null : false;
                }
            }, Change.NONE);
            if (done == null) continue;
            if (done) LD_SEARCH.tableChanged();
            return done;
        }
        return false;
    }

    /** The characters of a candidate with the keys that the user typed for each one, "" if they are not known */
    public static List<LimePhrases.Unit> typedUnits(Mapping candidate) {
        List<String> characters = LimePhrases.characters(candidate.getWord());
        LimeLd.Found found = candidate.getFound();
        String code = candidate.getCode() == null ? "" : candidate.getCode();
        int[] cuts = characters.size() == 1 ? new int[]{code.length()} : found == null ? new int[0] : found.cuts;
        int sum = 0;
        for (int cut : cuts) sum += cut;
        boolean known = cuts.length == characters.size() && sum <= code.length() && (found == null || (found.flags & LimeLd.SHORT_CODE) == 0);
        List<LimePhrases.Unit> units = new ArrayList<>();
        int place = 0;
        for (int i = 0; i < characters.size(); i++) {
            // The last cut of a prediction has only the typed keys, and the code goes on.
            boolean cutShort = i == characters.size() - 1 && found != null && (found.flags & LimeLd.UNFINISHED) != 0 && sum < code.length();
            units.add(new LimePhrases.Unit(known && !cutShort ? code.substring(place, place + cuts[i]).trim() : "", characters.get(i)));
            if (known) place += cuts[i];
        }
        return units;
    }

    /**
     * The complete codes of the present table. Keys without a tone and unknown keys get the code that fits, the most used one first. A
     * character without a code has the key "". Not in the main thread.
     */
    public List<LimePhrases.Unit> completeUnits(List<LimePhrases.Unit> units) {
        String table = tableName;
        if (!isValidTableName(table)) return units;
        List<LimePhrases.Unit> complete = readNow((db, signal) -> {
            List<LimePhrases.Unit> list = new ArrayList<>();
            for (LimePhrases.Unit unit : units) {
                try (Cursor row = db.rawQuery("SELECT code FROM " + table + " WHERE word=? AND ifnull(code,'')<>'' AND instr(code,' ')=0"
                        + " ORDER BY code=? DESC, substr(code,1,length(?))=? DESC, " + LearnedWords.uses(db, table) + " DESC, basescore DESC, _id LIMIT 1",
                        new String[]{unit.character, unit.key, unit.key, unit.key}, signal)) {
                    list.add(new LimePhrases.Unit(row.moveToFirst() ? row.getString(0) : "", unit.character));
                }
            }
            return list;
        });
        return complete == null ? units : complete;
    }

    /** The character itself, and then the others with the same keys, for the correction in 記住新詞. Not in the main thread. */
    public List<LimePhrases.Unit> charactersLike(LimePhrases.Unit unit) {
        String table = tableName;
        List<LimePhrases.Unit> list = new ArrayList<>();
        list.add(unit);
        if (!isValidTableName(table) || unit.key.isEmpty()) return list;
        boolean phonetic = LIME.DB_TABLE_PHONETIC.equals(table);
        String keys = phonetic ? unit.key.replaceAll("[3467]", "") : unit.key;
        readNow((db, signal) -> {
            Set<String> seen = new HashSet<>(Collections.singleton(unit.character));
            // The right tone first, then the other tones
            try (Cursor rows = db.rawQuery("SELECT word,code FROM " + table + " WHERE " + (phonetic ? "code3r" : "code") + "=? AND length(word)=1"
                    + " ORDER BY code=? DESC, " + LearnedWords.uses(db, table) + " DESC, basescore DESC, _id LIMIT 60", new String[]{keys, unit.key}, signal)) {
                while (rows.moveToNext()) {
                    if (seen.add(rows.getString(0))) list.add(new LimePhrases.Unit(rows.getString(1), rows.getString(0)));
                }
            }
            return null;
        });
        return list;
    }

    /** See {@link LdSearch#newSearch}. */
    public int newLdSearch(String keys) {
        return learnsWithLimeCore() ? LD_SEARCH.newSearch(keys) : 0;
    }

    /** The input ended: a commit, a cancel, or the last Backspace. It never waits. */
    public void endLdInput() {
        if (learnsWithLimeCore()) LD_SEARCH.endInput(learningSwitches());
    }

    /** For a candidate of typed keys, of each table. See {@link LdSearch#commit}. */
    public void commitLd(Mapping picked, boolean isFirst, Runnable commitText) {
        if (learnsWithLimeCore()) LD_SEARCH.commit(picked.getWord(), picked.getFound(), isFirst, commitText);
        else commitText.run();
    }

    /** See {@link LdSearch#countedInputs}. */
    public List<String> countedLdInputs(boolean taking) {
        return learnsWithLimeCore() ? LD_SEARCH.countedInputs(taking) : new ArrayList<>();
    }

    /** See {@link LdSearch#learn}. It never waits. */
    public void learnLdPhrases(List<String> phrases, boolean picked) {
        if (learnsWithLimeCore()) LD_SEARCH.learn(phrases, picked, learningSwitches());
    }

    /** What the user switched off, for lime-core. The order has one switch for each kind of keyboard. */
    private int learningSwitches() {
        boolean order = isPhysicalKeyboardPressed ? mLIMEPref.getPhysicalKeyboardSortSuggestions() : mLIMEPref.getSortSuggestions();
        return (mLIMEPref.getLearnPhrase() ? 0 : LimeLearn.KNOWN_ONLY) | (mLIMEPref.getLearnRelatedWord() ? 0 : LimeLearn.NO_PAIRS)
                | (order ? 0 : LimeLearn.NO_ORDER);
    }

    private static boolean learnsWithLimeCore() {
        return FirstStart.enabled;
    }

    /** Replaces the whole database. The learned words of the old one are gone. */
    private void replaceDatabase(FileWork replacement) throws IOException {
        whileClosed(live -> {
            replacement.run(live);
            FirstStart.endPause(live);
            LD_SEARCH.forgetPhrases();
        });
        ensureCurrentDatabase();
    }

    // ---------------------------------------------------------------- LIME 7

    /**
     * After an update of LIME, it looks which language model the new one has. Before it, {@link #needsFirstStart} does not know. It also
     * deletes the model file of the first test builds of LIME 7. Their learning.db stays, because it can have words of the user.
     */
    public void prepareModel() throws IOException {
        SuppliedDatabase.prepare(mContext);
        LimeDatabaseFile.delete(new File(mContext.getNoBackupFilesDir(), "ld_model_1.db"));
        if (!needsFirstStart()) SuppliedDatabase.deleteCopy(mContext);
    }

    /** @return true if {@link #runFirstStart} has something to do, also after a restore or an import */
    public boolean needsFirstStart() {
        return FirstStart.enabled && !checkDBConnection() && (FirstStart.isNeeded(db) || FirstStart.needsWords(db));
    }

    /** @return true if lime-core refused this database less than a day ago. Then LIME does not try it again by itself. */
    public boolean isFirstStartPaused() {
        return FirstStart.isPaused(mContext.getDatabasePath(LIME.DATABASE_NAME));
    }

    /**
     * Brings this database to LIME 7, while the user types. No import and no restore may run at the same time. {@link #whileClosed} stops it.
     *
     * @return false if it was stopped. Then try again later.
     * @throws IOException if it is not possible now. The database is still complete.
     */
    public boolean runFirstStart() throws IOException {
        waitForTextImport();
        boolean done;
        FILE_LOCK.readLock().lock(); // Nobody can replace the file.
        try {
            done = FirstStart.run(mContext, mContext.getDatabasePath(LIME.DATABASE_NAME), () -> CLOSINGS.get() > 0);
            if (learnsWithLimeCore() && !checkDBConnection()) LearnedWords.forgetWaiting(db, databaseFile());
        } finally {
            FILE_LOCK.readLock().unlock();
        }
        if (done) {
            SuppliedDatabase.deleteCopy(mContext);
            LD_SEARCH.modelChanged();
            org.limeime.SearchServer.resetCache(true);
        }
        return done;
    }

    /** Brings all changes into the one file, after the close of the own connection. A damaged file can still be replaced. */
    private static void settle(File live) throws IOException {
        LimeCore.Result result = LimeCore.settle(live);
        if (result.code == LimeCore.DATABASE_BUSY) throw new IOException(live.getName() + " is still in use");
        if (result.code != LimeCore.OK && result.code != LimeCore.NO_DATABASE) Log.w(TAG, "settle(): " + result);
    }

    /** True if LIME had to start with the default database, and the user has not seen that yet. */
    public static boolean hasDamageNotice(Context context) {
        return LimeDatabaseFile.damageNotice(context).exists();
    }

    /** The message about it, or 0. */
    public static int damageNoticeText(Context context) {
        return LimeDatabaseFile.damageNoticeText(context);
    }

    /** The message with its date, or null. */
    public static String damageNoticeMessage(Context context) {
        return LimeDatabaseFile.damageNoticeMessage(context);
    }

    /** The user has seen it. */
    public static void clearDamageNotice(Context context) {
        LimeDatabaseFile.clearDamageNotice(context);
    }
}

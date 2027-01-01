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

import android.content.ContentValues;
import android.content.Context;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import android.database.sqlite.SQLiteException;
import android.os.Looper;
import android.os.SystemClock;
import android.util.Log;
import android.util.Pair;
import android.util.SparseArray;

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
import java.util.function.Supplier;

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
 *   <li>Handles dual-code mapping for physical keyboards</li>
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
    /** The version row of emoji.db (DATA_VERSION in scripts/build_emoji_db.py). Only another text brings a new file into lime.db. */
    public final static String EMOJI_DATA_VERSION = "17.0-2";
    /** emoji.db has it before each name that counts only as the complete word (NAME_MARK in scripts/build_emoji_db.py). */
    private final static String EMOJI_NAME_MARK = "\uE000";
    // Scored English dictionary payload (docs/ENG_AUTO_COMPLETION.md). Self-versioned via
    // an im(code='dictionary', title='version') row — independent of DATABASE_VERSION.
    private final static String DICTIONARY_DATA_VERSION = "1.0";
    private final static String DICTIONARY_TABLE = "dictionary";
    private final static String DICTIONARY_PAYLOAD_TABLE = "dictionary_data";
    private final static String EMOJI_TABLE_DATA = "emoji_data";
    private final static String EMOJI_TABLE_FTS = "emoji_fts";
    private final static String EMOJI_TABLE_USER = "emoji_user";

    //Jeremy '15, 6, 1 between search clause without using related column for better sorting order.

    //private final static Boolean fuzzySearch = false;
    // hold database connection when database is in maintainable. Jeremy '15,5,23
    private static volatile boolean databaseOnHold = false; // learning threads poll it

    //Jeremy '11,8,5
    private final static String INITIAL_RESULT_LIMIT = "15";
    private final static String FINAL_RESULT_LIMIT = "210";
    //private final static int INITIAL_RELATED_LIMIT = 5;
    private final static int COMPOSING_CODE_LENGTH_LIMIT = 16; //Jeremy '12,5,30 changed from 12 to 16 because of improved performance using binary tree.
    private final static int DUALCODE_COMPOSING_LIMIT = 16; //Jeremy '12,5,30 changed from 7 to 16 because of improved performance using binary tree.
    private final static int DUALCODE_NO_CHECK_LIMIT = 2; //Jeremy '12,5,30 changed from 5 to 3 for phonetic correct valid code display.
    //private final static int BETWEEN_SEARCH_WAY_BACK_LEVELS = 5; //Jeremy '15,6,30

    private static boolean codeDualMapped = false;

    public enum EmojiLocale {
        EN,
        TW
    }

    public static class EmojiDataRow {
        public final String value;
        public final String cp;
        public final String groupName;
        public final String subgroup;
        public final int sortOrder;
        public final String nameEn;
        public final String nameTw;
        public final String tagsEn;
        public final String tagsTw;
        public final double version;

        public EmojiDataRow(String value, String cp, String groupName, String subgroup, int sortOrder,
                            String nameEn, String nameTw, String tagsEn, String tagsTw, double version) {
            this.value = value;
            this.cp = cp;
            this.groupName = groupName;
            this.subgroup = subgroup;
            this.sortOrder = sortOrder;
            this.nameEn = nameEn;
            this.nameTw = nameTw;
            this.tagsEn = tagsEn;
            this.tagsTw = tagsTw;
            this.version = version;
        }
    }

    /**
     * Checks if the current code has dual mapping enabled.
     * 
     * <p>Dual mapping allows a single key to map to multiple characters,
     * which is useful for certain physical keyboard layouts.
     * 
     * @return true if dual mapping is active, false otherwise
     */
    public static boolean isCodeDualMapped() {
        return codeDualMapped;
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
    /** Database column name for base frequency score from han converter */
    public final static String FIELD_BASESCORE = "basescore"; //jeremy '11,9,8 base frequency got from han converter when table loading.
    /** Database column name for phonetic code without tone symbols */
    public final static String FIELD_NO_TONE_CODE = "code3r";

    /** Virtual column name for exact match flag in query results */
    public final static String FILE_EXACT_MATCH = "exactmatch";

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
    //private final static String DESIREZ_ETEN_KEY_REMAP = 	"-`81v2uzrc9bdxasiqoknwme,j.l7634f0p;/-yh5tg/";
    //private final static String MILESTONE_ETEN_KEY_REMAP =  "-`81v2uzrc9bdxasiqoknwme,j.l7634f0p;/-yh5tg/";
    //private final static String MILESTONE3_ETEN_KEY_REMAP = "-h81v2uzrc9bdxasiqoknwme,j.l7634f0p;/-yh5tg/";
    private final static String DESIREZ_ETEN_DUALKEY = "o,ukm9iq5axesa"; // remapped from "qwer uiop,vlnm";
    private final static String DESIREZ_ETEN_DUALKEY_REMAP = "7634f0p;thg/-h"; // remapped from "1234 7890;-/='";
    private final static String CHACHA_ETEN_DUALKEY = ",uknljvcrx1?"; // remapped from "werszxchglb?" 
    private final static String CHACHA_ETEN_DUALKEY_REMAP = "7634f0p/g-hy"; // remapped from "1234789-/=';";
    private final static String XPERIAPRO_ETEN_DUALKEY = "o,ukm9iqa52z"; // remapped from "qweruiopm,df";
    private final static String XPERIAPRO_ETEN_DUALKEY_REMAP = "7634f0p;th/-"; // remapped from "12347890;'=-";
    private final static String MILESTONE_ETEN_DUALKEY = "o,ukm9iq5aec"; // remapped from "qweruiop,mvh";
    private final static String MILESTONE_ETEN_DUALKEY_REMAP = "7634f0p;th/-"; // remapped from "12347890;'=-";
    private final static String MILESTONE2_ETEN_DUALKEY = "o,ukm9iq5aer"; //remapped from "qweruiop,mvg";
    private final static String MILESTONE2_ETEN_DUALKEY_REMAP = "7634f0p;th/-";
    private final static String MILESTONE3_ETEN_DUALKEY = "5aew"; // ",mvt"
    private final static String MILESTONE3_ETEN_DUALKEY_REMAP = "th/-";
    private final static String ETEN_CHAR =
            "ㄚ|ㄅ|ㄒ|ㄉ|ㄧ|ㄈ|ㄐ|ㄏ|ㄞ|ㄖ|ㄎ|ㄌ|ㄇ|ㄋ|ㄛ|ㄆ|ㄟ|ㄜ|ㄙ|ㄊ|ㄩ|ㄍ|ㄝ|ㄨ|ㄡ|ㄠ" +
                    "|˙|ˊ|ˇ|ˋ|ㄑ|ㄢ|ㄣ|ㄤ|ㄥ|ㄦ|ㄗ|ㄘ|ㄓ|ㄔ|ㄕ|˙|ˊ|ˇ|ˋ|ㄑ|ㄢ|ㄣ|ㄤ|ㄓ|ㄔ|ㄕ|ㄥ|ㄦ|ㄗ|ㄘ";
    private final static String DESIREZ_ETEN_CHAR =
            "@|`|ㄚ|ㄅ|ㄒ|ㄉ|(ㄧ/ˇ)|ㄈ|ㄐ|ㄏ|(ㄞ/ㄢ)|ㄖ|ㄎ|(ㄌ/ㄕ)|(ㄇ/ㄘ)|(ㄋ/ㄦ)|(ㄛ/ㄣ)|(ㄆ/ㄤ)|(ㄟ/˙)" +
                    "|(ㄜ/ˋ)|ㄙ|ㄊ|(ㄩ/ㄑ)|(ㄍ/ㄥ)|(ㄝ/ˊ)|ㄨ|ㄡ|ㄠ" +
                    "|˙|ˊ|ˇ|ˋ|ㄑ|ㄢ|ㄣ|ㄤ|ㄥ|ㄦ|ㄗ|ㄘ|(ㄓ/ㄗ)|ㄔ|ㄕ|?";
    private final static String MILESTONE_ETEN_CHAR =
            "ㄦ|`|ㄚ|ㄅ|ㄒ|ㄉ|(ㄧ/ˇ)|ㄈ|ㄐ|(ㄏ/ㄦ)|(ㄞ/ㄢ)|ㄖ|ㄎ|ㄌ|(ㄇ/ㄘ)|ㄋ|(ㄛ/ㄣ)|(ㄆ/ㄤ)|(ㄟ/˙)" +
                    "|(ㄜ/ˋ)|ㄙ|ㄊ|(ㄩ/ㄑ)|(ㄍ/ㄥ)|(ㄝ/ˊ)|ㄨ|ㄡ|ㄠ" +
                    "|˙|ˊ|ˇ|ˋ|ㄑ|ㄢ|ㄣ|ㄤ|ㄥ|ㄦ|ㄗ|ㄘ|(ㄓ/ㄗ)|ㄔ|ㄕ|ㄥ";
    private final static String MILESTONE2_ETEN_CHAR =
            "ㄦ|`|ㄚ|ㄅ|ㄒ|ㄉ|(ㄧ/ˇ)|ㄈ|(ㄐ/ㄦ)|ㄏ|(ㄞ/ㄢ)|ㄖ|ㄎ|ㄌ|(ㄇ/ㄘ)|ㄋ|(ㄛ/ㄣ)|(ㄆ/ㄤ)|(ㄟ/˙)" +
                    "|(ㄜ/ˋ)|ㄙ|ㄊ|(ㄩ/ㄑ)|(ㄍ/ㄥ)|(ㄝ/ˊ)|ㄨ|ㄡ|ㄠ" +
                    "|˙|ˊ|ˇ|ˋ|ㄑ|ㄢ|ㄣ|ㄤ|ㄥ|ㄦ|ㄗ|ㄘ|(ㄓ/ㄗ)|ㄔ|ㄕ|ㄥ";
    private final static String MILESTONE3_ETEN_CHAR =
            "ㄦ|ㄘ|ㄚ|ㄅ|ㄒ|ㄉ|ㄧ|ㄈ|ㄐ|ㄏ|ㄞ|ㄖ|ㄎ|ㄌ|(ㄇ/ㄘ)|ㄋ|ㄛ|ㄆ|ㄟ|ㄜ|ㄙ|(ㄊ/ㄦ)|ㄩ|ㄍ|ㄝ|ㄨ|ㄡ|ㄠ" +
                    "|˙|ˊ|ˇ|ˋ|ㄑ|ㄢ|ㄣ|ㄤ|(ㄍ/ㄥ)|ㄦ|ㄗ|ㄘ|(ㄓ/ㄗ)|ㄔ|ㄕ|ㄥ";

    private final static String ETEN26_KEY = "qazwsxedcrfvtgbyhnujmikolp,.";
    private final static String ETEN26_KEY_REMAP_INITIAL = "y8lhnju2vkzewr1tcsmba9dixq<>";
    private final static String ETEN26_KEY_REMAP_FINAL = "y8lhnju7vk6ewr1tcsm3a94ixq<>";
    private final static String ETEN26_DUALKEY_REMAP = "o,gf;5p-s0/.pbdz2";
    private final static String ETEN26_DUALKEY = "yhvewrscpaxqs3467";
    private final static String ETEN26_CHAR_INITIAL =
            "(ㄗ/ㄟ)|ㄚ|ㄠ|(ㄘ/ㄝ)|ㄙ|ㄨ|ㄧ|ㄉ|(ㄕ/ㄒ)|ㄜ|ㄈ|(ㄍ/ㄑ)|(ㄊ/ㄤ)|(ㄐ/ㄓ)|ㄅ|ㄔ|(ㄏ/ㄦ)|(ㄋ/ㄣ)|ㄩ|ㄖ|(ㄇ/ㄢ)|ㄞ|ㄎ|ㄛ|(ㄌ/ㄥ)|(ㄆ/ㄡ)|，|。";
    private final static String ETEN26_CHAR_FINAL =
            "(ㄗ/ㄟ)|ㄚ|ㄠ|(ㄘ/ㄝ)|ㄙ|ㄨ|ㄧ|˙|(ㄕ/ㄒ)|ㄜ|ˊ|(ㄍ/ㄑ)|(ㄊ/ㄤ)|(ㄐ/ㄓ)|ㄅ|ㄔ|(ㄏ/ㄦ)|(ㄋ/ㄣ)|ㄩ|ˇ|(ㄇ/ㄢ)|ㄞ|ˋ|ㄛ|(ㄌ/ㄥ)|(ㄆ/ㄡ)|，|。";

    //Jeremy '12,5,31 use dual codes instead of initial/final remap for Hsu phonetic keyboard
    private final static String HSU_KEY = "azwsxedcrfvtgbyhnujmikolpq,.";
    private final static String HSU_KEY_REMAP_INITIAL = "hylnju2vbzfwe18csm5a9d.xq`<>";
    private final static String HSU_KEY_REMAP_FINAL = "hyl7ju6vb3fwe18csm4a9d.xq`<>";
    private final static String HSU_DUALKEY_REMAP = "g8t5r/-,okip0;n2z";
    private final static String HSU_DUALKEY = "vbf45x/uhecsad763";
    private final static String HSU_CHAR_INITIAL =
            "(ㄘ/ㄟ)|ㄗ|ㄠ|ㄙ|ㄨ|(ㄧ/ㄝ)|ㄉ|(ㄕ/ㄒ)|ㄖ|ㄈ|(ㄔ/ㄑ)|ㄊ|(ㄍ/ㄜ)|ㄅ|ㄚ|(ㄏ/ㄛ)|(ㄋ/ㄣ)|ㄩ|(ㄐ/ㄓ)|(ㄇ/ㄢ)|ㄞ|(ㄎ/ㄤ)|ㄡ|(ㄌ/ㄥ/ㄦ)|ㄆ|q|，|。";
    private final static String HSU_CHAR_FINAL =
            "(ㄘ/ㄟ)|ㄗ|ㄠ|(ㄙ/˙)|ㄨ|(ㄧ/ㄝ)|(ㄉ/ˊ)|(ㄕ/ㄒ)|ㄖ|(ㄈ/ˇ)|(ㄔ/ㄑ)|ㄊ|(ㄍ/ㄜ)|ㄅ|ㄚ|(ㄏ/ㄛ)|(ㄋ/ㄣ)|ㄩ|(ㄐ/ㄓ/ˋ)|(ㄇ/ㄢ)|ㄞ|(ㄎ/ㄤ)|ㄡ|(ㄥ/ㄦ)|ㄆ|q|，|。";

    private final static String DESIREZ_KEY = "@qazwsxedcrfvtgbyhnujmik?olp,.";
    private final static String DESIREZ_BPMF_KEY_REMAP = "1qaz2wsedc5tg6yh4uj8ik9ol0;-,.";
    private final static String DESIREZ_BPMF_DUALKEY_REMAP = "xrfvb3n7m,.p/";
    private final static String DESIREZ_BPMF_DUALKEY = "sedcg6h4jkl0;";
    private final static String DESIREZ_DUALKEY_REMAP = "1234567890;-/='";
    private final static String DESIREZ_DUALKEY = "qwertyuiop,vlnm";
    private final static String DESIREZ_BPMF_CHAR =
            "ㄅ|ㄆ|ㄇ|ㄈ|ㄉ|ㄊ|(ㄋ/ㄌ)|(ㄍ/ㄐ)|(ㄎ/ㄑ)|(ㄏ/ㄒ)|ㄓ|ㄔ|(ㄕ/ㄖ)|(ˊ/ˇ)|ㄗ|(ㄘ/ㄙ)|(ˋ/˙)" +
                    "|ㄧ|(ㄨ/ㄩ)|ㄚ|ㄛ|(ㄜ/ㄝ)|ㄞ|ㄟ|(ㄠ/ㄡ)|(ㄢ/ㄣ)|(ㄤ/ㄥ)|ㄦ|,|.";
    private final static String DESIREZ_DAYI_CHAR =
            "@|(言/石)|人|心|(牛/山)|革|水|(目/一)|日|鹿|(四/工)|土|禾|(王/糸)|手|馬|(門/火)|鳥|魚|(田/艸)|月|雨|"
                    + "(米/木)|立|?|(足/口)|(女/竹)|(金/耳)|(力/虫)|舟";


    private final static String CHACHA_KEY = "qazwsxedcrfvtgbyhnujmik?olp,.";
    private final static String CHACHA_BPMF_KEY_REMAP = "qax2scedb5t3yh4uj68k.9o/0p-<>";
    private final static String CHACHA_BPMF_DUALKEY_REMAP = "1zwrfvnmgi,7l;";
    private final static String CHACHA_BPMF_DUALKEY = "qxsedchjt8k6op";
    private final static String CHACHA_DUALKEY_REMAP = "123456789-/=';";
    private final static String CHACHA_DUALKEY = "wersdfzxchglb?";
    private final static String CHACHA_BPMF_CHAR =
            "(ㄅ/ㄆ)|(ㄇ/ㄈ)|ㄌ|ㄉ|(ㄊ/ㄋ)|(ㄏ/ㄒ)|(ㄍ/ㄐ)|(ㄎ/ㄑ)|ㄖ|ㄓ|(ㄔ/ㄕ)|ˇ|ㄗ|(ㄘ/ㄙ)|ˋ|ㄧ|(ㄨ/ㄩ)|(ˊ/˙)" +
                    "|(ㄚ/ㄛ)|(ㄜ/ㄝ)|ㄡ|ㄞ|(ㄟ/ㄠ)|ㄥ|ㄢ|(ㄣ/ㄤ)|ㄦ|,|.";

    private final static String XPERIAPRO_KEY = "qazZwsxXedcCrfvVtgbByhnNujmMik`~ol'\"pP!/@";
    private final static String XPERIAPRO_BPMF_KEY_REMAP = "1qaz2wsx3edc4rfv5tgb6yhn7ujm8ik,9ol.0p;/-";
    //private final static String XPERIAPRO_BPMF_DUALKEY_REMAP = 		"";
    //private final static String XPERIAPRO_BPMF_DUALKEY = 			"";
    private final static String XPERIAPRO_DUALKEY_REMAP = "1234567890;,=-";
    private final static String XPERIAPRO_DUALKEY = "qwertyuiopm.df";
    //private final static String XPERIAPRO_BPMF_CHAR =; // Use BPMF_CHAR 

    private final static String MILESTONE = "milestone";
    private final static String MILESTONE2 = "milestone2";
    private final static String MILESTONE3 = "milestone3";
    private final static String MILESTONE_DUALKEY_REMAP = "1234567890;'=-";
    private final static String MILESTONE_DUALKEY = "qwertyuiop,mhv";
    private final static String MILESTONE_KEY = "qazwsxedcrfvtgbyhnujmik,ol.p/?";
    private final static String MILESTONE_BPMF_CHAR =
            "(ㄅ/ㄆ)|ㄇ|ㄈ|(ㄉ/ㄊ)|ㄋ|ㄌ|(ㄍ/ˇ)|ㄎ|ㄏ|(ㄐ/ˋ)|ㄑ|ㄒ|(ㄓ/ㄔ)|ㄕ|ㄖ|(ㄗ/ˊ)|ㄘ|ㄙ|(ㄧ/˙)" +
                    "|ㄨ|ㄩ|(ㄚ/ㄛ)|ㄜ|(ㄝ/ㄤ)|(ㄞ/ㄟ)|ㄠ|ㄡ|(ㄢ/ㄣ)|ㄥ|ㄦ";
    private final static String MILESTONE_DAYI_CHAR =
            "(言/石)|人|心|(牛/山)|革|水|(目/一)|日|鹿|(四/工)|土|禾|(王/糸)|手|馬|(門/火)|鳥|魚|(田/艸)|月|雨|"
                    + "(米/木)|立|(力/虫)|(足/口)|女|舟|(金/耳)|竹|?";

    private final static String MILESTONE2_DUALKEY_REMAP = "1234567890;'=-";
    private final static String MILESTONE2_DUALKEY = "qwertyuiop,mgv";


    private final static String MILESTONE3_KEY = "1qaz2wsx3edc4rfv5tgb6yhn7ujm8ik,9ol.0p/";
    private final static String MILESTONE3_DUALKEY_REMAP = ";";
    private final static String MILESTONE3_DUALKEY = ",";
    private final static String MILESTONE3_BPMF_DUALKEY_REMAP = ";/-";
    private final static String MILESTONE3_BPMF_DUALKEY = "l.p";
    private final static String MILESTONE3_BPMF_CHAR =
            "ㄅ|ㄆ|ㄇ|ㄈ|ㄉ|ㄊ|ㄋ|ㄌ|ˇ|ㄍ|ㄎ|ㄏ|ˋ|ㄐ|ㄑ|ㄒ|ㄓ|ㄔ|ㄕ|ㄖ|ˊ|ㄗ|ㄘ|ㄙ|˙|" +
                    "ㄧ|ㄨ|ㄩ|ㄚ|ㄛ|ㄜ|ㄝ|ㄞ|ㄟ|(ㄠ/ㄤ)|(ㄡ/ㄥ)|ㄢ|ㄣ|ㄥ";
    private final static String MILESTONE3_DAYI_CHAR =
            "言|石|人|心|牛|山|革|水|目|一|日|鹿|四|工|土|禾|王|糸|手|馬|門|火|鳥|魚|田|" +
                    "艸|月|雨|米|木|立|(力/虫)|足|口|女|舟|金|耳|竹";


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
    private final Map<String, HashMap<String, String>> keysDualMap = new ConcurrentHashMap<>();

    private volatile String lastCode = "";
    private volatile String lastValidDualCodeList = "";

    private File filename = null;
    private String tableName = "custom";

      private int count = 0;
    // Jeremy '15,5,23 for new progress listener progress status update
    private int progressPercentageDone = 0;
    private String progressStatus;

    private boolean finish = false;

    private boolean isPhysicalKeyboardPressed = false;

    private static ConcurrentHashMap<String, Boolean> blackListCache = null;

    private final LIMEPreferenceManager mLIMEPref;

    private final Context mContext;

    private Thread importThread = null;
    private Thread exportThread = null;
    private volatile boolean threadAborted = false;

    /** The last text import replaced its table. */
    private volatile boolean importSucceeded = false;

    // Han and Emoji Databases
    private LimeHanConverter hanConverter;
    /** hanconvertv2.db was copied in this process. */
    private static boolean hanDBIsCurrent;

    private final int SLEEP_DELAY_100_MS = 100;
    /**
     * Initializes the LIME database with the given context.
     *
     * <p>This constructor:
     * <ul>
     *   <li>Initializes the SQLite database helper</li>
     *   <li>Creates a LIMEPreferenceManager instance</li>
     *   <li>Initializes the blacklist cache</li>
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


        blackListCache = new ConcurrentHashMap<>(LIME.LIMEDB_CACHE_SIZE);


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
        record.setScore(getCursorInt(cursor, LIME.DB_COLUMN_SCORE));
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
        // Emoji payload currency is NOT decided here. ensureCurrentDatabase() ->
        // refreshEmojiDataIfNeeded() runs on every open/restore/factory-reset (right after
        // getWritableDatabase() in the constructor), re-creates the emoji tables
        // idempotently, and imports/refreshes data gated on the im-table version row
        // (im.code='emoji', title='version'), not on the DB user_version. Gating emoji on
        // an onUpgrade(oldVersion<103) line was insufficient and contributed to the #88
        // restore-crash family (a restored DB can claim a current version but carry stale
        // schema, skipping onUpgrade). Do NOT reintroduce a version-gated emoji line here;
        // the same rule applies to the English dictionary payload.
        if (oldVersion < 104) {
            ensureCj4Schema(dbin);
        }
        // LIME DB 105 goal 2: the post-104 schema/keyboard repairs (cj4/tricode schema and the
        // computernum / cangjie-semicolon / limenumsym2 keyboards) plus the standard-IM
        // imkeys/imkeynames backfill become a ONE-TIME, version-gated migration. SQLiteOpenHelper
        // runs onUpgrade only when the stored version < DATABASE_VERSION and stamps the version
        // itself afterwards, so a 105 stamp GUARANTEES the DB is complete. That guarantee lets the
        // every-load net in ensureCurrentDatabase() be removed (the bundled seed ships at 104 so a
        // fresh install completes here; a restore of any pre-105 backup re-runs onUpgrade). Emoji
        // is NOT gated here — it floats free of user_version and stays in refreshEmojiDataIfNeeded
        // (see the DB 103 note above).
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

        if (!force_reload && db != null && db.isOpen()) {
            try (Cursor cursor = db.rawQuery("SELECT 1", null)) {
                return true;
            } catch (Exception e) {
                Log.w(TAG, "openDBConnection(): existing database handle is stale, reopening", e);
                try {
                    db.close();
                } catch (Exception closeError) {
                    Log.e(TAG, "Error closing stale database handle", closeError);
                }
            }
        }

        if (force_reload) {
            try {
                // Use the helper's own close() rather than a raw db.close(): a raw close
                // leaves this SQLiteOpenHelper holding a stale handle, so a later
                // getWritableDatabase() (e.g. restoredToDefault deletes + recreates the DB
                // file) can hand back a dead connection and throw "attempt to re-open an
                // already-closed object". close() drops the cached connection so the
                // getWritableDatabase() below opens the (new) file fresh.
                close();
            } catch (Exception e) {
                Log.e(TAG, "Error in database operation", e);
            }
        }
        db = this.getWritableDatabase();
        databaseOnHold = false;
        return db != null && db.isOpen();
    }

    public void ensureCurrentDatabase() {
        if (checkDBConnection()) {
            return;
        }

        // Guard against a stale handle (restoredToDefault deletes + recreates the DB file):
        // make sure we hold a live, open connection before issuing the cj4 DDL below.
        if (db == null || !db.isOpen()) {
            db = this.getWritableDatabase();
        }

        // LIME DB 105: the schema/keyboard repairs and the imkeys/imkeynames backfill moved to
        // the one-time version < 105 migration in onUpgrade() — SQLiteOpenHelper runs it only on a
        // version increase and stamps the version itself, so a 105 DB is complete and there is
        // nothing to repair on every open. Only content-currency refreshes remain here: emoji and
        // the English dictionary float free of user_version (gated on their own im-table version
        // rows, per the DB 103 note in onUpgrade) and are cheap no-ops when already current.
        refreshEmojiDataIfNeeded();
        refreshDictionaryDataIfNeeded();
        repairPhoneticKeyboardType();
        RelatedUpdate.startIfNeeded(db, mContext, () -> org.limeime.SearchServer.resetCache(true));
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
            if (rows.isEmpty()) return;
            String layout = rows.get(0).getKeyboard();
            String stored = mLIMEPref.getParameterString("phonetic_keyboard_type", LIME.DB_TABLE_PHONETIC);
            String present = mLIMEPref.getPhoneticKeyboardType();
            boolean nameOfIphone = !present.equals(stored);
            setPhoneticKeyboardType(stored, nameOfIphone && LIME.DB_TABLE_PHONETIC.equals(layout) ? LIME.IM_PHONETIC_STANDARD
                    : PhoneticKeyboardType.repaired(present, layout));
        } catch (android.database.SQLException e) {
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
     * Learning calls this before it reads or writes, and waits here as long as the database is held. The caller
     * must not hold a lock then, because the holder or the main thread can need it. The main thread never waits.
     */
    public void waitForDatabaseToLearn() {
        Looper mainLooper = Looper.getMainLooper();
        if (mainLooper != null && Looper.myLooper() == mainLooper) return;
        while (databaseOnHold && Thread.currentThread() != importThread) SystemClock.sleep(SLEEP_DELAY_100_MS);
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

        if (DEBUG)
            Log.i(TAG, "clearTable()");
        waitForTextImport();

        if (countRecords(tableName, null, null) > 0)
            db.delete(tableName, null, null);


        finish = false;
        resetImConfig(tableName);

        if (blackListCache != null)
            blackListCache.clear();//Jeremy '12, 6,3 clear black list cache after mapping file updated 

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
    public synchronized int addOrUpdateRelatedPhraseRecord(String pword, String cword) {

        //Jeremy '12,4,17 !checkDBConnection() when db is restoring or replaced.
        if (cannotSaveWord()) return -1;

        // Jeremy '11,6,12
        // Return if not learning related words and cword is not null (recording word frequency in IM relatedlist field)
        if (!mLIMEPref.getLearnRelatedWord() && cword != null) return -1;

        // Remove all the chinese symbols from the related words
        if (mLIMEPref.getLearnRelatedWord()) {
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

        int score = 1;

        ContentValues cv = new ContentValues();
        try {
            // An import between the search and the write could give the number of the row to another pair.
            db.beginTransaction();
            try {
                Mapping munit = this.isRelatedPhraseExistOnDB(db, pword, cword);

                if (munit == null) {
                    cv.put(LIME.DB_RELATED_COLUMN_PWORD, pword);
                    cv.put(LIME.DB_RELATED_COLUMN_CWORD, cword);
                    cv.put(LIME.DB_RELATED_COLUMN_USERSCORE, score);
                    db.insert(LIME.DB_TABLE_RELATED, null, cv);
                    dictotal++;
                    mLIMEPref.setTotalUserdictRecords(String.valueOf(dictotal));
                    if (DEBUG)
                        Log.i(TAG, "addOrUpdateRelatedPhraseRecord(): new record, dictotal:" + dictotal);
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
        } catch (Exception e) {
            Log.e(TAG, "Error in addOrUpdateRelatedPhraseRecord() database operation", e);
        }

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
    public synchronized void addOrUpdateMappingRecord(String code, String word) {
        addOrUpdateMappingRecord(this.tableName, code, word, -1);
    }

    /**
     * Adds or updates a mapping record in the specified table.
     * 
     * <p>This method handles user dictionary learning for code-to-word mappings:
     * <ul>
     *   <li>If the mapping doesn't exist, creates a new record</li>
     *   <li>If the mapping exists, updates the score</li>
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
    public synchronized void addOrUpdateMappingRecord(String table, String code, String word, int score) {
        //String code = preProcessingRemappingCode(raw_code);  //Jeremy '12,6,4 the code is build from mapping.getcode() should not do remap again.
        if (DEBUG)
            Log.i(TAG, "addOrUpdateMappingRecord(), code = '" + code + "'. word=" + word + ", score =" + score);
        //Jeremy '12,4,17 !checkDBConnection() when db is restoring or replaced.
        if (cannotSaveWord()) return;

        try {
            Mapping munit = isMappingExistOnDB(db, table, code, word);
            ContentValues cv = new ContentValues();

            if (munit == null) {
                if (!code.isEmpty() && !word.isEmpty()) {

                    cv.put(FIELD_CODE, code);
                    removeFromBlackList(code);  // remove from black list if it listed. Jeremy 12,6, 4
                    if (table.equals(LIME.DB_TABLE_PHONETIC)) {
                        String noToneCode = code.replaceAll("[ 3467]", "");
                        cv.put(FIELD_NO_TONE_CODE, noToneCode);//Jeremy '12,6,1, add missing space
                        removeFromBlackList(noToneCode); // remove from black list if it listed. Jeremy 12,6, 4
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
     *   <li>For regular mapping records: updates the score in the IM table</li>
     * </ul>
     * 
     * <p>The score increment helps the system learn which mappings are preferred
     * by the user, improving future suggestions.
     * 
     * @param srcUnit The Mapping object containing the record to update
     */
    public synchronized void addScore(Mapping srcUnit) {
        addScore(srcUnit, tableName);
    }

    /** The user can switch the table before this runs, so the caller names the table of the pick. */
    public synchronized void addScore(Mapping srcUnit, String table) {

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
                    // An import can have replaced the related words since the candidate was read, and then its row number
                    // belongs to another pair. So the two words decide, and the number only between equal pairs.
                    db.execSQL("UPDATE related SET score = IFNULL(score, 0) + 1 WHERE _id = (SELECT _id FROM related"
                            + " WHERE pword = ? AND cword = ? ORDER BY _id = ? DESC, _id LIMIT 1)",
                            new Object[]{srcUnit.getPword(), srcUnit.getWord(), srcUnit.getId()});
                } else {
                    if (!isValidTableName(table)) return;
                    // Jeremy 11',7,29  update according to word instead of ID, may have multiple records matching word but with diff code/id
                    // The candidate can be older than its row, so a pick must not lower the saved score.
                    db.execSQL("UPDATE " + table + " SET " + FIELD_SCORE + " = MAX(IFNULL(" + FIELD_SCORE + ",0), ?) + 1"
                            + " WHERE " + FIELD_WORD + " = ?", new Object[]{srcUnit.getScore(), srcUnit.getWord()});
                }
            }
        } catch (Exception e) {
            Log.e(TAG, "Error in database operation", e);
        }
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
                cursor = db.query(table, null, FIELD_WORD + " = ?", new String[]{keyword}, null,
                        null, FIELD_SCORE + " DESC", null);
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
                            munit.setWord(getCursorString(cursor, FIELD_WORD));
                            munit.setExactMatchToWordRecord();
                            munit.setScore(getCursorInt(cursor, FIELD_SCORE));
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
     *   <li>Whether composing text is being built (affects dual code handling)</li>
     * </ul>
     * 
     * <p>If the code length exceeds COMPOSING_CODE_LENGTH_LIMIT and composingText
     * is true, returns the original code without conversion.
     * 
     * @param code The input code to convert
     * @param table The table name (determines conversion rules)
     * @param composingText If true, this is for composing text display (may use dual codes)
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

        String keyboardType = mLIMEPref.getPhysicalKeyboardType();
        String phonetickeyboardtype = mLIMEPref.getPhoneticKeyboardType();
        String keyTable = table;

        if (DEBUG)
            Log.i(TAG, "keyToKeyName():code:" + code +
                    " lastValidDualCodeList=" + lastValidDualCodeList +
                    " table:" + table + " tableName:" + tableName +
                    " isPhysicalKeyboardPressed:" + isPhysicalKeyboardPressed +
                    " keyboardType: " + keyboardType +
                    " composingText:" + composingText);


        if (isPhysicalKeyboardPressed) {
            if (composingText && table.equals(LIME.DB_TABLE_PHONETIC)) {// doing composing popup
                keyTable = table + keyboardType + phonetickeyboardtype;
            } else if (composingText)
                keyTable = table + keyboardType;
        } else if (composingText && tableName.equals(LIME.DB_TABLE_PHONETIC)) {
            keyTable = table + phonetickeyboardtype;
        }
        if (DEBUG)
            Log.i(TAG, "keyToKeyName():keyTable:" + keyTable);

        // Read only once: a search on another thread can change it in between.
        String dualCodes = null;
        if (composingText) {// building composing text and get dual mapped codes		

            if (!code.equals(lastCode)) {
                // un-synchronized cache. do the preprocessing again.
                //preProcessingForExtraQueryConditions(preProcessingRemappingCode(code));
                getMappingByCode(code, false, false);
            }
            dualCodes = lastValidDualCodeList;
            if (dualCodes != null) {
                if (DEBUG)
                    Log.i(TAG, "keyToKeyName():lastValidDualCodeList:" + lastValidDualCodeList +
                            " table:" + table + " tableName:" + tableName);
                //code = dualCodeList;
                if (tableName.equals(LIME.DB_TABLE_PHONETIC)) {
                    keyTable = LIME.DB_TABLE_PHONETIC;
                    keyboardType = LIME.KEYBOARD_NORMAL;
                    phonetickeyboardtype = LIME.IM_PHONETIC_KEYBOARD_PHONETIC;
                }
                if (tableName.equals(LIME.DB_TABLE_DAYI)) {
                    keyTable = LIME.DB_TABLE_DAYI;
                    keyboardType = LIME.KEYBOARD_NORMAL;
                }

            }
        }

        if (DEBUG)
            Log.i(TAG, "keyToKeyName():code:" + code +
                    " table:" + table + " tableName:" + tableName + " keyTable:" + keyTable);

        if (keysDefMap.get(keyTable) == null
                || Objects.requireNonNull(keysDefMap.get(keyTable)).isEmpty()) {

            String keyString, keynameString, finalKeynameString = null;
            //Jeremy 11,6,4 Load keys and keynames from im table.
            keyString = configuredImKeys != null
                    ? configuredImKeys : getImConfig(table, "imkeys");
            keynameString = configuredImKeynames != null
                    ? configuredImKeynames : getImConfig(table, "imkeynames");

            // Force the system to use the Default KeyString for Array Keyboard
            if (table.equals(LIME.DB_TABLE_ARRAY)) {
                keyString = "";
                keynameString = "";
            }

            if (DEBUG)
                Log.i(TAG, "keyToKeyName(): load from db: imKeys:keyString=" + keyString + ", imKeynames=" + keynameString);

            if (table.equals(LIME.DB_TABLE_PHONETIC) || table.equals(LIME.DB_TABLE_DAYI) ||
                    keyString.isEmpty() || keynameString.isEmpty()) {
                switch (table) {
                    case LIME.DB_TABLE_CJ:
                    case LIME.DB_TABLE_CJ4:
                    case LIME.DB_TABLE_SCJ:
                    case LIME.DB_TABLE_CJ5:
                    case LIME.DB_TABLE_ECJ:
                        keyString = CJ_KEY;
                        keynameString = CJ_CHAR;
                        break;
                    case LIME.DB_TABLE_PHONETIC:
                        if (composingText) {  // building composing text popup
                            if (phonetickeyboardtype.equals(LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN)) {
                                keyString = ETEN_KEY;
                                if (keyboardType.equals(MILESTONE) && isPhysicalKeyboardPressed)
                                    keynameString = MILESTONE_ETEN_CHAR;
                                else if (keyboardType.equals(MILESTONE2) && isPhysicalKeyboardPressed)
                                    keynameString = MILESTONE2_ETEN_CHAR;
                                else if (keyboardType.equals(MILESTONE3) && isPhysicalKeyboardPressed)
                                    keynameString = MILESTONE3_ETEN_CHAR;
                                else if (keyboardType.equals("desireZ") && isPhysicalKeyboardPressed)
                                    keynameString = DESIREZ_ETEN_CHAR;
                                else
                                    keynameString = ETEN_CHAR;
                            } else if (phonetickeyboardtype.startsWith(LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN26)) {
                                keyString = ETEN26_KEY;
                                keynameString = ETEN26_CHAR_INITIAL;
                                finalKeynameString = ETEN26_CHAR_FINAL;
                            } else if (phonetickeyboardtype.startsWith(LIME.IM_PHONETIC_KEYBOARD_HSU)) {
                                keyString = HSU_KEY;
                                keynameString = HSU_CHAR_INITIAL;
                                finalKeynameString = HSU_CHAR_FINAL;
                            } else if ((keyboardType.equals(MILESTONE) || keyboardType.equals(MILESTONE2))
                                    && isPhysicalKeyboardPressed) {
                                keyString = MILESTONE_KEY;
                                keynameString = MILESTONE_BPMF_CHAR;
                            } else if (keyboardType.equals(MILESTONE3) && isPhysicalKeyboardPressed) {
                                keyString = MILESTONE3_KEY;
                                keynameString = MILESTONE3_BPMF_CHAR;
                            } else if (keyboardType.equals("desireZ") && isPhysicalKeyboardPressed) {
                                keyString = DESIREZ_KEY;
                                keynameString = DESIREZ_BPMF_CHAR;
                            } else if (keyboardType.equals("chacha") && isPhysicalKeyboardPressed) {
                                keyString = CHACHA_KEY;
                                keynameString = CHACHA_BPMF_CHAR;
                            } else if (keyboardType.equals("xperiapro") && isPhysicalKeyboardPressed) {
                                keyString = XPERIAPRO_KEY;
                                keynameString = BPMF_CHAR;
                            } else {
                                keyString = BPMF_KEY;
                                keynameString = BPMF_CHAR;
                            }

                        } else {
                            keyString = BPMF_KEY;
                            keynameString = BPMF_CHAR;
                        }
                        break;
                    case LIME.DB_TABLE_ARRAY:
                        keyString = ARRAY_KEY;
                        keynameString = ARRAY_CHAR;
                        break;
                    case LIME.DB_TABLE_DAYI:
                        if (isPhysicalKeyboardPressed && composingText) { // only do this on composing mapping popup
                            switch (keyboardType) {
                                case MILESTONE:
                                case MILESTONE2:
                                    keyString = MILESTONE_KEY;
                                    keynameString = MILESTONE_DAYI_CHAR;
                                    break;
                                case MILESTONE3:
                                    keyString = MILESTONE3_KEY;
                                    keynameString = MILESTONE3_DAYI_CHAR;
                                    break;
                                case "desireZ":
                                    keyString = DESIREZ_KEY;
                                    keynameString = DESIREZ_DAYI_CHAR;
                                    break;
                                default:
                                    keyString = DAYI_KEY;
                                    keynameString = DAYI_CHAR;
                                    break;
                            }
                        } else {
                            keyString = DAYI_KEY;
                            keynameString = DAYI_CHAR;
                        }
                        break;
                }
            }
            if (DEBUG)
                Log.i(TAG, "keyToKeyname():keyboardType:" + keyboardType + " phonetickeyboardtype:" + phonetickeyboardtype +
                        " composing?:" + composingText +
                        " keyString:" + keyString + " keynameString:" + keynameString + " finalkeynameString:" + finalKeynameString);
            if (!keyString.isEmpty()) {
                HashMap<String, String> keyMap = new HashMap<>();
                HashMap<String, String> finalKeyMap = null;
                if (finalKeynameString != null)
                    finalKeyMap = new HashMap<>();

                String[] charlist = keynameString.split("\\|");
                String[] finalCharlist = null;

                if (finalKeyMap != null)
                    finalCharlist = finalKeynameString.split("\\|");

                // Ignore the exception of key name mapping.
                try {
                    for (int i = 0; i < keyString.length(); i++) {
                        keyMap.put(keyString.substring(i, i + 1), charlist[i]);
                        if (finalKeyMap != null)
                            finalKeyMap.put(keyString.substring(i, i + 1), finalCharlist[i]);
                    }
                } catch (Exception e) {
                    Log.e(TAG, "Error parsing key mapping", e);
                }

                keyMap.put("|", "|"); //put the seperator for multi-code display
                // The final map comes first: another thread that finds the other one needs both.
                if (finalKeyMap != null)
                    keysDefMap.put("final_" + keyTable, finalKeyMap);
                keysDefMap.put(keyTable, keyMap);
            }

        }


        // Starting doing key to keyname conversion ------------------------------------
        if (keysDefMap.get(keyTable) == null
                || Objects.requireNonNull(keysDefMap.get(keyTable)).isEmpty()) {
            if (DEBUG)
                Log.i(TAG, "keyToKeyName():nokeysDefMap found!!");
            return code;

        } else {
            if (composingText &&
                    (dualCodes != null)) //Jeremy '11,10,6 bug fixed on rmapping returning orignal code.
                code = dualCodes;
            if (DEBUG)
                Log.i(TAG, "keyToKeyName():lastValidDualCodeList=" + lastValidDualCodeList);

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
                    if (phonetickeyboardtype.startsWith(LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN26) &&
                            (code.equals("q") || code.equals("w")
                                    || code.equals("d") || code.equals("f")
                                    || code.equals("j") || code.equals("k"))) {
                        // Dual mapped INITIALS have words mapped for ��and �� for ETEN26
                        assert keyMap != null;
                        c = keyMap.get(code);
                    } else if (phonetickeyboardtype.startsWith(LIME.IM_PHONETIC_KEYBOARD_HSU)) //Jeremy '12,5,31 process hsu with dual code mapping only.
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
                            if (tableName.equals(LIME.DB_TABLE_PHONETIC)
                                    && i > 1
                                    && code.substring(0, i).matches(".+[sdfj ]$")
                                    && phonetickeyboardtype.startsWith(LIME.IM_PHONETIC_KEYBOARD_HSU)) {
                                if (DEBUG)
                                    Log.i(TAG, "preProcessingRemappingCode() hsu finalremap, subcode = " + code.substring(0, i));
                                c = keyMap.get(code.substring(i, i + 1));
                            } else if (tableName.equals(LIME.DB_TABLE_PHONETIC)
                                    && i > 1
                                    && code.substring(0, i).matches(".+[dfjk ]$")
                                    && phonetickeyboardtype.startsWith(LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN26)) {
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

    private static final boolean probePerformance = false;
    
    /**
     * Retrieves mapping records that match the given code.
     * 
     * <p>This is the core query method for the IME. It performs a sophisticated
     * search that includes:
     * <ul>
     *   <li>Code preprocessing and remapping</li>
     *   <li>Dual code expansion (for physical keyboards)</li>
     *   <li>Between search (finds partial matches like "ab", "abc" when searching "abcd")</li>
     *   <li>No-tone code search (for phonetic table)</li>
     *   <li>Result sorting by exact match, code length, and score</li>
     * </ul>
     * 
     * <p>The method respects user preferences for:
     * <ul>
     *   <li>Sort suggestions (different for soft vs physical keyboard)</li>
     *   <li>Result limit (INITIAL_RESULT_LIMIT or FINAL_RESULT_LIMIT)</li>
     * </ul>
     * 
     * <p>Results are marked with exact match flags and sorted to prioritize:
     * <ol>
     *   <li>Exact matches with single-character words</li>
     *   <li>Exact matches</li>
     *   <li>Longer code matches</li>
     *   <li>Shorter code matches (up to 5 characters)</li>
     *   <li>Score and base score (if sorting enabled)</li>
     * </ol>
     * 
     * @param code The input code to search for
     * @param softKeyboard If true, uses soft keyboard sorting preference; if false, uses physical keyboard preference
     * @param getAllRecords If true, returns up to FINAL_RESULT_LIMIT records; if false, returns up to INITIAL_RESULT_LIMIT
     * @return List of Mapping objects matching the code, sorted by relevance, or null if database error
     */
    public List<Mapping> getMappingByCode(String code, boolean softKeyboard, boolean getAllRecords) {

        String codeOrig = code;

        long startTime=0;
        if (DEBUG||probePerformance) {
            startTime = System.currentTimeMillis();
            Log.i(TAG,"getMappingByCode(): code='" + code + ", table=" + tableName + ", getAllRecords=" + getAllRecords);
        }

        //Jeremy '12,5,1 !checkDBConnection() when db is restoring or replaced.
        if (checkDBConnection()) return null;


        boolean sort;
        if (softKeyboard) sort = mLIMEPref.getSortSuggestions();
        else sort = mLIMEPref.getPhysicalKeyboardSortSuggestions();
        isPhysicalKeyboardPressed = !softKeyboard;

        // Add by Jeremy '10, 3, 27. Extension on multi table query.
        lastCode = code;
        lastValidDualCodeList = null; // reset the lastValidDualCodeList
        List<Mapping> result = null;

        //Two-steps query with code pre-processing. Jeremy '11,6,15
        // Step.1 Code re-mapping.  
        code = preProcessingRemappingCode(code);
        code = code.toLowerCase(Locale.US); //Jeremy '12,4,1 moved from SearchService.getMappingByCode();
        // Step.2 Build extra getMappingByCode conditions. (e.g. dualcode remap)
        Pair<String, String> extraConditions = preProcessingForExtraQueryConditions(code);
        String extraSelectClause = "";
        String extraExactMatchClause = "";
        if (extraConditions != null) {
            extraSelectClause = extraConditions.first;
            extraExactMatchClause = extraConditions.second;
        }
        //Jeremy '11,6,11 separated suggestions sorting option for physical keyboard


        try {
            if (!code.isEmpty()) {

                try {


                    Cursor cursor;
                    // Jeremy '11,8,2 Query noToneCode instead of code for code contains no tone symbols
                    // Jeremy '12,6,5 rewrite to consistent with expanddualcode
                    // Jeremy '15,6,6 always search no tone code for phonetic. The db will be upgraded in onUprade if code3r is not present

                    String codeCol = FIELD_CODE;

                    String front = "";
                    boolean tonesRemoved = false;
                    if (tableName.equals(LIME.DB_TABLE_PHONETIC) && !isCodeDualMapped()) {
                        String keys = code.trim();
                        code = withoutPickingSpace(typedTones(code), true);
                        tonesRemoved = !code.trim().equals(keys);
                    }
                    final String typed = code;
                    final boolean tonePresent = code.matches(".+[3467 ].*"); // Tone symbols present in any locoation except the first character
                    final boolean toneNotLast = code.matches(".+[3467 ].+"); // Tone symbols present in any locoation except the first and last character

                    if (tableName.equals(LIME.DB_TABLE_PHONETIC)) {
                        // Layouts with dual codes have no LD, so they need no front.
                        if (!isCodeDualMapped()) {
                            front = firstSyllable(code);
                            if (front.trim().length() >= code.trim().length()) front = "";
                        }
                        if (tonePresent) {
                            //LD phrase if tone symbols present but not in last character or in last character but the length > 4
                            // (phonetic combinations never has length >4)
                            if (toneNotLast || (code.length() > 4)) {
                                code = code.replaceAll("[3467 ]", "");
                                tonesRemoved = true;
                            }

                        } else { // no tone symbols present, check NoToneCode column
                            codeCol = FIELD_NO_TONE_CODE;
                        }
                        code = code.trim();
                    }


                    String selectClause;
                    String sortClause;
                    String escapedCode = code.replaceAll("'", "''");
                    int codeLen = code.length();

                    String limitClause = (getAllRecords) ? FINAL_RESULT_LIMIT : INITIAL_RESULT_LIMIT;

                    //Jeremy '15, 6, 1 between search clause without using related column for better sorting order.
                    //if(betweenSearch){
                    String exactMatchCondition = " (" + codeCol + " ='" + escapedCode + "' " + extraExactMatchClause + ") ";
                    int similarCodeCandidates = mLIMEPref.getSimilarCodeCandidates();
                    if (similarCodeCandidates <= 0) {
                        selectClause = exactMatchCondition;
                    } else {
                        selectClause = expandBetweenSearchClause(codeCol, code) + extraSelectClause;
                    }
                    // Sort key order (issue #49 follow-up):
                    //   1. exactmatch DESC                      -- exact hits always above partial hits
                    //   2. length(code) >= codeLen              -- at-least-as-long-as-typed first
                    //   3. exactmatch-with-score single-char priority / score DESC / basescore DESC
                    //                                           -- when `sort` pref is on, score now
                    //                                              dominates over code-length so picks
                    //                                              from the partial-match list can
                    //                                              float to the top after score bumps
                    //   4. (length(code) <= 5) * length(code)   -- tiebreaker among equal-score rows
                    //   5. _id ASC                              -- source insertion order for exact duplicate codes
                    sortClause = "exactmatch desc, (length(" + codeCol + ") >= " + codeLen + " ) desc, ";


                    StringBuilder sortClauseBuilder = new StringBuilder(sortClause);
                    if (sort) {
                        sortClauseBuilder.append("( exactmatch = 1 and ( score > 0 or  basescore >0) and length(word)=1) desc, ");
                        sortClauseBuilder.append("score desc, basescore desc, ");
                    }
                    sortClauseBuilder.append("(length(" + codeCol + ") <= " + (Math.min(codeLen, 5)) + " )*length(" + codeCol + ") desc, ");
                    sortClauseBuilder.append("_id asc");
                    String finalSortClause = sortClauseBuilder.toString();

                    String selectString = "select _id, code, code3r, word, score, basescore, " + exactMatchCondition + " as exactmatch  " +
                            " from " + tableName + " where word is not null and " + selectClause +
                            " order by " + finalSortClause + " limit " + limitClause;
                    cursor = db.rawQuery(selectString, null);

                    if (DEBUG)
                        Log.i(TAG, "getMappingByCode() between search select string:" + selectString);


                    // Jeremy '11,8,5 limit initial getMappingByCode to limited records
                    // Jeremy '11,6,15 Using getMappingByCode with preprocessed code and extra getMappingByCode conditions.

                    if (cursor != null) {
                        result = buildQueryResult(code, codeOrig, cursor, getAllRecords, !tonesRemoved);
                        cursor.close();
                        if (!front.isEmpty() && similarCodeCandidates > 0) {
                            result = withFrontCharacters(result, typed, front, codeLen, sort, getAllRecords);
                        }
                    }

                } catch (SQLiteException e) {
                    Log.e(TAG, "Error in database operation", e);
                    result = null; // An extra query failed. The caller would keep the incomplete list in its cache.
                }
            }
        } catch (Exception e) {
            Log.e(TAG, "Error in database operation", e);
            result = null;
        }

        if(DEBUG|| probePerformance){
            Log.i(TAG,"getMappingByCode() time elapsed = " + (System.currentTimeMillis() - startTime));
        }

        return result;
    }

    private static final String TONES = "3467 ";

    /** The first syllable of standard phonetic keys, with its tone: su3cl3 gives su3, sucl3 gives su. */
    static String firstSyllable(String code) {
        int end = 0;
        for (String part : new String[]{"1qaz2wsxedcrfv5tgbyhn", "ujm", "8ik,9ol.0p;/-"}) {
            if (end < code.length() && part.indexOf(code.charAt(end)) >= 0) end++;
        }
        if (end > 0 && end < code.length() && TONES.indexOf(code.charAt(end)) >= 0) end++;
        return code.substring(0, end);
    }

    /** Another search in between. The reading line still belongs to the code before it, so it needs no new search. */
    public <T> T keepLastCode(Supplier<T> search) {
        String code = lastCode, dualCodes = lastValidDualCodeList;
        try {
            return search.get();
        } finally {
            lastCode = code;
            lastValidDualCodeList = dualCodes;
        }
    }

    /**
     * Of several tones in a row the last one counts, if the syllable has a character with it: cl63 is searched as
     * cl3. Otherwise they stay as typed: su37, because ㄋㄧ˙ has no character. The space is the first tone.
     *
     * <p>The search, the runtime phrase and the pick all ask here. It looks into the table only after two tones in
     * a row. For standard keys. In 許氏 and 倚天 26 the key after a tone is a consonant, so nothing changes there.
     */
    public String lastTones(String code) {
        try {
            return typedTones(code);
        } catch (SQLiteException e) {
            Log.e(TAG, "Error in database operation", e);
            return code;
        }
    }

    /** {@link #lastTones} for a search, which must not go on if the table could not be read. */
    private String typedTones(String code) {
        if (!code.matches(".*[^3467 ][3467 ]+[3467].*") || !LIME.DB_TABLE_PHONETIC.equals(tableName)
                || isCodeDualMapped() || checkDBConnection()) return code;
        StringBuilder kept = new StringBuilder();
        for (String rest = code; !rest.isEmpty(); ) {
            int end = Math.max(1, firstSyllable(rest).length()), last = end;
            while (last < rest.length() && TONES.indexOf(rest.charAt(last)) >= 0) last++;
            while (last > end && rest.charAt(last - 1) == ' ') last--;
            String syllable = rest.substring(0, end);
            if (last > end && end > 1 && TONES.indexOf(rest.charAt(end - 1)) >= 0) {
                String toned = rest.substring(0, end - 1) + rest.charAt(last - 1);
                syllable = lookUp("where " + FIELD_CODE + " = ? and length(word) = 1 limit 1", toned).isEmpty()
                        ? rest.substring(0, last) : toned;
                end = last;
            }
            kept.append(syllable);
            rest = rest.substring(end);
        }
        return kept.toString();
    }

    /**
     * The typed keys that say something, for the runtime phrase: no space that is no tone, and only the last of
     * several tones in a row, see {@link #lastTones}. The table can have no phrases, so here a character with the first tone is enough.
     * Every other decision is the one of the lookup.
     */
    public String searchKeys(String typed) {
        if (typed == null || !LIME.DB_TABLE_PHONETIC.equals(tableName)) return typed;
        String standard = preProcessingRemappingCode(typed).toLowerCase(Locale.US);
        if (isCodeDualMapped() || standard.length() != typed.length()) return typed;
        String kept;
        try {
            kept = typedTones(standard);
            if (kept.indexOf(' ') >= 0) {
                if (checkDBConnection()) return typed;
                kept = withoutPickingSpace(kept, false);
            }
        } catch (SQLiteException e) {
            Log.e(TAG, "Error in database operation", e);
            return typed;
        }
        if (kept.length() == typed.length()) return typed;
        StringBuilder keys = new StringBuilder();
        for (int i = 0; i < typed.length() && keys.length() < kept.length(); i++) {
            if (standard.charAt(i) == kept.charAt(keys.length())) keys.append(typed.charAt(i));
        }
        return keys.toString();
    }

    /**
     * The typed keys without the spaces that say nothing, for the lookup. A space after a tone says nothing. After
     * other keys it is the first tone if the table has such a reading and every earlier syllable has a tone or a
     * space. Otherwise the user types without tones, and the space only starts a pick, so the list must not change.
     * A space that keeps two syllables apart always stays: 5 ul4 is 只要, 5ul4 is one syllable.
     */
    private String withoutPickingSpace(String code, boolean needsPhrase) {
        if (code.indexOf(' ') < 0) return code;
        StringBuilder kept = new StringBuilder();
        boolean tonesTyped = true;
        for (String rest = code; !rest.isEmpty(); ) {
            String syllable = firstSyllable(rest);
            if (syllable.isEmpty()) {
                if (rest.charAt(0) != ' ' || kept.length() == 0) kept.append(rest.charAt(0));
                rest = rest.substring(1);
                continue;
            }
            rest = rest.substring(syllable.length());
            if (!syllable.endsWith(" ")) {
                tonesTyped &= syllable.length() > 1 && TONES.indexOf(syllable.charAt(syllable.length() - 1)) >= 0;
                kept.append(syllable);
                continue;
            }
            String keys = syllable.substring(0, syllable.length() - 1), next = rest.replaceAll("^ +", "");
            boolean firstTone = firstSyllable(keys + next).replaceAll("[3467 ]+$", "").length() > keys.length();
            if (!firstTone && tonesTyped) {
                if (kept.length() == 0 || !needsPhrase) {
                    firstTone = !lookUp("where " + FIELD_CODE + " = ? and length(word) = 1 limit 1", keys).isEmpty();
                } else {
                    List<String> syllables = new ArrayList<>();
                    List<Mapping> phrases = tonedPhrases(kept + syllable, syllables, "_id", "1");
                    // At the end, only a phrase of this length can use the tone.
                    firstTone = phrases != null && !phrases.isEmpty()
                            && (!next.isEmpty() || length(phrases.get(0)) == syllables.size());
                }
            }
            kept.append(firstTone ? syllable : keys);
        }
        return kept.toString();
    }

    /**
     * Keeps the characters of the first syllable within reach, however many rows match the whole input.
     *
     * <p>With a typed tone, the phrases that match it come first: up to three, then five characters of the first
     * syllable, then the other phrases and characters. Rows that contradict a tone, such as 諸 for 56j4, are last.
     *
     * <p>Without a tone the phrases keep their order, because a code such as 5c can also be the first keys of 正好.
     * The places of single characters are filled again: first the characters among the first three rows that match
     * the whole input, then the front characters, then the others. If more than three rows would still stand before
     * the first front character, five of them follow the third row.
     */
    private List<Mapping> withFrontCharacters(List<Mapping> rows, String typed, String front, int codeLength,
                                              boolean sort, boolean getAllRecords) {
        final int limit = Integer.parseInt(INITIAL_RESULT_LIMIT);
        final String order = sort ? "score desc, basescore desc, _id" : "_id";
        boolean toned = TONES.indexOf(front.charAt(front.length() - 1)) >= 0;
        List<Mapping> fronts = lookUp("where " + (toned ? FIELD_CODE : FIELD_NO_TONE_CODE)
                + " = ? and length(word) = 1 order by " + order, front.trim());
        List<String> syllables = new ArrayList<>();
        List<Mapping> phrases = tonedPhrases(typed, syllables, order, getAllRecords ? FINAL_RESULT_LIMIT : INITIAL_RESULT_LIMIT);
        if (fronts.isEmpty() && phrases == null) return rows;

        HashSet<String> known = new HashSet<>();
        for (Mapping m : fronts) known.add(m.getWord());
        Mapping more = null;
        if (phrases != null) {
            for (Mapping m : phrases) known.add(m.getWord());
            int leading = 0;
            List<Mapping> likely = new ArrayList<>();
            while (leading < Math.min(3, phrases.size()) && length(phrases.get(leading)) <= syllables.size()) {
                likely.add(phrases.get(leading++));
            }
            List<Mapping> ordered = likelyFirst(fronts, likely);
            if (!getAllRecords && (ordered.size() > limit || phrases.size() == limit)) more = hasMoreRecordsMark();
            if (more != null && ordered.size() > limit) ordered = ordered.subList(0, limit);
            int visible = Math.min(5, ordered.size());
            List<Mapping> result = new ArrayList<>(phrases.subList(0, leading));
            result.addAll(ordered.subList(0, visible));
            result.addAll(phrases.subList(leading, phrases.size()));
            result.addAll(ordered.subList(visible, ordered.size()));
            for (Mapping m : rows) {
                if (m.isHasMoreRecordsMarkRecord()) more = m;
                else if (!known.contains(m.getWord())) {
                    if (m.isExactMatchToCodeRecord()) m.setPartialMatchToCodeRecord();
                    result.add(m);
                }
            }
            if (more != null) result.add(more);
            return result;
        }

        boolean cut = !getAllRecords && fronts.size() > limit;
        if (cut) more = hasMoreRecordsMark();
        List<Mapping> characters = new ArrayList<>();
        List<Mapping> others = new ArrayList<>();
        List<Mapping> likely = new ArrayList<>();
        for (int i = 0; i < rows.size(); i++) {
            Mapping m = rows.get(i);
            if (i < 3 && length(m) > 1) likely.add(m);
            if (m.isHasMoreRecordsMarkRecord()) more = m;
            else if (length(m) == 1 && !known.contains(m.getWord())) {
                (i < 3 && m.getCode() != null && m.getCode().length() >= codeLength ? characters : others).add(m);
            }
        }
        fronts = likelyFirst(fronts, likely);
        characters.addAll(cut ? fronts.subList(0, limit) : fronts);
        characters.addAll(others);
        List<Mapping> result = new ArrayList<>();
        Iterator<Mapping> next = characters.iterator();
        for (Mapping m : rows) {
            if (m.isHasMoreRecordsMarkRecord()) continue;
            if (length(m) != 1) result.add(m);
            else if (next.hasNext()) result.add(next.next());
        }
        while (next.hasNext()) result.add(next.next());
        // A lone initial has only its symbol, such as ㄋ. It needs no better place.
        if (result.indexOf(fronts.get(0)) > 3 && fronts.get(0).getWord().charAt(0) > '\u312f') {
            List<Mapping> visible = new ArrayList<>(fronts.subList(0, Math.min(5, fronts.size())));
            result.removeAll(visible);
            result.addAll(3, visible);
        }
        if (more != null) result.add(more);
        return result;
    }

    /** The user most likely picks the characters that start the first phrases. */
    private static List<Mapping> likelyFirst(List<Mapping> fronts, List<Mapping> phrases) {
        LinkedHashSet<String> starts = new LinkedHashSet<>();
        for (Mapping m : phrases) starts.add(m.getWord().substring(0, m.getWord().offsetByCodePoints(0, 1)));
        List<Mapping> ordered = new ArrayList<>();
        for (String word : starts) for (Mapping m : fronts) if (word.equals(m.getWord())) ordered.add(m);
        for (Mapping m : fronts) if (!starts.contains(m.getWord())) ordered.add(m);
        return ordered;
    }

    /**
     * The phrases that match every typed tone, or null if there is no tone to match. Phrase rows have no tones, so
     * each character needs a row of its own with the typed reading. A neutral tone after the first syllable is often
     * only a way to speak, so it fits every tone. A phrase must have the characters of all complete syllables that it
     * covers: 56j4w first finds phrases of three characters, then 植物.
     */
    private List<Mapping> tonedPhrases(String typed, List<String> syllables, String order, String limit) {
        StringBuilder tones = new StringBuilder();
        List<String> readings = new ArrayList<>();
        List<String> codes = new ArrayList<>();
        StringBuilder plain = new StringBuilder();
        for (String rest = typed; !rest.isEmpty(); ) {
            String syllable = firstSyllable(rest);
            if (syllable.isEmpty()) return null;
            syllables.add(syllable);
            rest = rest.substring(syllable.length());
            char tone = syllable.charAt(syllable.length() - 1);
            boolean toned = syllable.length() > 1 && TONES.indexOf(tone) >= 0;
            String keys = toned ? syllable.substring(0, syllable.length() - 1) : syllable;
            codes.add(plain.append(keys).toString());
            if (!toned) continue;
            boolean anyTone = tone == '7' && syllables.size() > 1;
            tones.append(" and (length(word) < ").append(syllables.size()).append(" or substr(word,").append(syllables.size())
                    .append(",1) in (select word from ").append(tableName).append(" where ")
                    .append(anyTone ? FIELD_NO_TONE_CODE : FIELD_CODE).append(" = ?))");
            readings.add(anyTone ? keys : syllable.trim());
        }
        int count = syllables.size();
        if (count < 2 || readings.isEmpty()) return null;

        String all = plain.toString();
        StringBuilder where = new StringBuilder("where ((code3r >= ? and code3r < ? and length(word) >= " + count + ")");
        List<String> arguments = new ArrayList<>();
        arguments.add(all);
        arguments.add(all.substring(0, all.length() - 1) + (char) (all.charAt(all.length() - 1) + 1));
        for (int i = 2; i < count; i++) {
            where.append(" or (code3r = ? and length(word) = ").append(i).append(")");
            arguments.add(codes.get(i - 1));
        }
        arguments.addAll(readings);
        arguments.add(all);
        List<Mapping> phrases = lookUp(where + ")" + tones + " order by length(word) > " + count
                + ", min(length(code3r), " + all.length() + ") desc, code3r = ? desc, " + order + " limit " + limit,
                arguments.toArray(new String[0]));
        for (Mapping m : phrases) {
            if (length(m) == count && all.equalsIgnoreCase(m.getCode().replaceAll("(?<=.)[3467 ]", ""))) m.setExactMatchToCodeRecord();
        }
        return phrases;
    }

    /** Rows of the current table as partial matches, each word once. */
    private List<Mapping> lookUp(String clause, String... arguments) {
        List<Mapping> found = new ArrayList<>();
        HashSet<String> words = new HashSet<>();
        try (Cursor cursor = db.rawQuery("select _id, code, code3r, word, score, basescore from " + tableName + " " + clause, arguments)) {
            while (cursor.moveToNext()) {
                Mapping m = new Mapping();
                m.setId(getCursorString(cursor, FIELD_ID));
                m.setCode(getCursorString(cursor, FIELD_CODE));
                m.setCodeorig(lastCode);
                m.setWord(getCursorString(cursor, FIELD_WORD));
                m.setScore(getCursorInt(cursor, FIELD_SCORE));
                m.setBasescore(getCursorInt(cursor, FIELD_BASESCORE));
                m.setPartialMatchToCodeRecord();
                if (words.add(m.getWord())) found.add(m);
            }
        }
        return found;
    }

    private static int length(Mapping m) {
        return m.getWord().codePointCount(0, m.getWord().length());
    }

    private static Mapping hasMoreRecordsMark() {
        Mapping mark = new Mapping();
        mark.setCode("has_more_records");
        mark.setWord("...");
        mark.setHasMoreRecordsMarkRecord();
        return mark;
    }

    /**
     * Expands a search clause to include partial code matches using between search.
     * 
     * <p>This method creates a SQL WHERE clause that matches codes in a hierarchical manner:
     * <ul>
     *   <li>For code "abcd", it matches: "a", "ab", "abc", and codes starting with "abcd"</li>
     *   <li>Prefix matches are limited to the first 5 characters (or code length if shorter)</li>
     *   <li>Uses a BETWEEN-style range query (>= code AND < nextCode) for codes starting with the full code</li>
     * </ul>
     * 
     * <p>Example: For code "abc", this generates:
     * <pre>
     * code = 'a' or code = 'ab' or (code >= 'abc' and code < 'abd')
     * </pre>
     * 
     * <p>This allows finding mappings even when the user hasn't typed the complete code yet,
     * improving the user experience by showing suggestions as they type.
     * 
     * <p>The method properly escapes single quotes in the code to prevent SQL injection.
     * 
     * @param searchColumn The database column name to search in (e.g., "code" or "code3r")
     * @param code The input code to expand (will be escaped for SQL safety)
     * @return A SQL WHERE clause string with OR conditions for partial matches and a range query
     */
    private String expandBetweenSearchClause(String searchColumn, String code) {

        StringBuilder selectClause = new StringBuilder();

        int len = code.length();
        int end = (len > 5) ? 6 : len;

        if (len > 1) {
            for (int j = 0; j < end - 1; j++) {
                selectClause.append(searchColumn).append("= '").append(code.substring(0, j + 1).replaceAll("'", "''")).append("' or ");
            }
        }
        char[] chArray = code.toCharArray();
        chArray[code.length() - 1]++;
        String nextCode = new String(chArray);
        selectClause.append(" (").append(searchColumn).append(" >= '").append(code.replaceAll("'", "''")).append("' and ").append(searchColumn).append(" <'").append(nextCode.replaceAll("'", "''")).append("') ");
        if (DEBUG)
            Log.i(TAG, "expandBetweenSearchClause() selectClause: " + selectClause);
        return selectClause.toString();
    }

    /**
     * Preprocesses and remaps input codes based on keyboard type.
     * 
     * <p>This method handles keyboard-specific code remapping:
     * <ul>
     *   <li>Physical keyboard remapping (e.g., Milestone, DesireZ, ChaCha)</li>
     *   <li>Phonetic keyboard remapping (e.g., ETEN, ETEN26, HSU)</li>
     *   <li>Shifted key remapping (for soft keyboards)</li>
     * </ul>
     * 
     * <p>The remapping is cached in memory for performance. Different remapping
     * tables are used based on the combination of table name, physical keyboard type,
     * and phonetic keyboard type.
     * 
     * <p>For phonetic keyboards with dual code support (ETEN26, HSU), this method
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
            String keyboardType = mLIMEPref.getPhysicalKeyboardType();
            String phoneticKeyboardType = mLIMEPref.getPhoneticKeyboardType();
            String keyString = "", keyRemapString = "", finalKeyRemapString = null;
            StringBuilder newcode = new StringBuilder(code);
            String remaptable = tableName;

            // Build cached hashmap remapping table name 
            if (isPhysicalKeyboardPressed) {
                if (tableName.equals(LIME.DB_TABLE_PHONETIC))
                    remaptable = tableName + keyboardType + phoneticKeyboardType;
                else
                    remaptable = tableName + keyboardType;
            } else if (tableName.equals(LIME.DB_TABLE_PHONETIC))
                remaptable = tableName + phoneticKeyboardType;


            // Build cached hashmap remapping table if it's not exist
            if (keysReMap.get(remaptable) == null
                    || Objects.requireNonNull(keysReMap.get(remaptable)).isEmpty()) {

                if (tableName.equals(LIME.DB_TABLE_PHONETIC) && phoneticKeyboardType.startsWith(LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN26)) {
                    keyString = ETEN26_KEY;
                    keyRemapString = ETEN26_KEY_REMAP_INITIAL;
                    finalKeyRemapString = ETEN26_KEY_REMAP_FINAL;
                } else if (tableName.equals(LIME.DB_TABLE_PHONETIC) && phoneticKeyboardType.startsWith(LIME.IM_PHONETIC_KEYBOARD_HSU)) {
                    keyString = HSU_KEY;
                    keyRemapString = HSU_KEY_REMAP_INITIAL;
                    finalKeyRemapString = HSU_KEY_REMAP_FINAL;
                } else if (tableName.equals(LIME.DB_TABLE_PHONETIC) && phoneticKeyboardType.equals(LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN)) {
                    keyString = ETEN_KEY;
                    //+ SHIFTED_NUMBERIC_KEY + SHIFTED_SYMBOL_KEY;
                    keyRemapString = ETEN_KEY_REMAP;
                    //+ SHIFTED_NUMBERIC_ETEN_KEY_REMAP + SHIFTED_SYMBOL_ETEN_KEY_REMAP;
                } else if (isPhysicalKeyboardPressed
                        && tableName.equals(LIME.DB_TABLE_PHONETIC) && keyboardType.equals("desireZ")) {
                    //Desire Z phonetic keyboard
                    keyString = DESIREZ_KEY;
                    keyRemapString = DESIREZ_BPMF_KEY_REMAP;
                } else if (isPhysicalKeyboardPressed
                        && tableName.equals(LIME.DB_TABLE_PHONETIC) && keyboardType.equals("chacha")) {
                    //Desire Z phonetic keyboard
                    keyString = CHACHA_KEY;
                    keyRemapString = CHACHA_BPMF_KEY_REMAP;
                } else if (isPhysicalKeyboardPressed
                        && tableName.equals(LIME.DB_TABLE_PHONETIC) && keyboardType.equals("xperiapro")) {
                    //XPERIA PRO phonetic keyboard
                    keyString = XPERIAPRO_KEY;
                    keyRemapString = XPERIAPRO_BPMF_KEY_REMAP;

                } else if (!isPhysicalKeyboardPressed) {
                    if (tableName.equals(LIME.DB_TABLE_DAYI) || tableName.equals("ez")
                            || tableName.equals(LIME.DB_TABLE_PHONETIC) && phoneticKeyboardType.equals(LIME.DB_TABLE_PHONETIC)) {
                        keyString = SHIFTED_NUMBERIC_KEY + SHIFTED_SYMBOL_KEY;
                        keyRemapString = SHIFTED_NUMBERIC_KEY_REMAP + SHIFTED_SYMBOL_KEY_REMAP;
                    } else if (tableName.equals(LIME.DB_TABLE_ARRAY)) {
                        keyString = SHIFTED_SYMBOL_KEY;
                        keyRemapString = SHIFTED_SYMBOL_KEY_REMAP;
                    }

                }

                if (DEBUG)
                    Log.i(TAG, "preProcessingRemappingCode(): keyString=\"" + keyString + "\";keyRemapString=\"" + keyRemapString + "\"");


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
     * Preprocesses code to build extra query conditions for dual code mapping.
     * 
     * <p>This method handles dual code mapping for physical keyboards where a single key
     * can map to multiple characters. It:
     * <ul>
     *   <li>Builds dual key mapping tables based on keyboard type (Milestone, DesireZ, etc.)</li>
     *   <li>Checks if the code contains dual-mapped characters</li>
     *   <li>Expands dual codes if needed (e.g., for phonetic codes with tone symbols in the middle)</li>
     *   <li>Returns additional SQL WHERE clause conditions for querying dual code variants</li>
     * </ul>
     * 
     * <p>Dual code mapping is used to support physical keyboards where certain keys can
     * produce different characters. For example, on a Milestone keyboard, the "q" key
     * might map to both "q" and "1" depending on context.
     * 
     * <p>The method returns a Pair containing:
     * <ul>
     *   <li>First element: Additional SELECT clause conditions (OR conditions for dual codes)</li>
     *   <li>Second element: Additional exact match conditions for dual codes</li>
     * </ul>
     * 
     * <p>If no dual code expansion is needed (code doesn't contain dual-mapped characters
     * and doesn't match expansion criteria), returns null.
     * 
     * <p>Special handling for phonetic table:
     * <ul>
     *   <li>If code has tone symbols in the middle (e.g., "a3b4"), expands dual codes</li>
     *   <li>Supports different phonetic keyboard types (ETEN, ETEN26, HSU)</li>
     * </ul>
     * 
     * <p>The dual code mapping tables are cached in memory for performance.
     * 
     * @param code The input code to process (already remapped by preProcessingRemappingCode)
     * @return Pair containing (SELECT clause, exact match clause) for dual codes, or null if no expansion needed
     */
    private Pair<String, String> preProcessingForExtraQueryConditions(String code) {
        if (DEBUG)
            Log.i(TAG, "preProcessingForExtraQueryConditions(): code = '" + code
                    + "', isPhysicalKeyboardPressed=" + isPhysicalKeyboardPressed);

        if (code != null) {
            String keyboardtype = mLIMEPref.getPhysicalKeyboardType();
            String phonetickeyboardtype = mLIMEPref.getPhoneticKeyboardType();
            StringBuilder dualcode;
            String dualKey = "";
            String dualKeyRemap = "";
            String remaptable = tableName;
            if (isPhysicalKeyboardPressed) {
                if (tableName.equals(LIME.DB_TABLE_PHONETIC))
                    remaptable = tableName + keyboardtype + phonetickeyboardtype;
                else
                    remaptable = tableName + keyboardtype;
            } else if (tableName.equals(LIME.DB_TABLE_PHONETIC)) {
                remaptable = tableName + phonetickeyboardtype;
            }


            if (keysDualMap.get(remaptable) == null
                    || Objects.requireNonNull(keysDualMap.get(remaptable)).isEmpty()) {
                if (tableName.equals(LIME.DB_TABLE_PHONETIC) && phonetickeyboardtype.startsWith(LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN26)) {
                    dualKey = ETEN26_DUALKEY;
                    dualKeyRemap = ETEN26_DUALKEY_REMAP;
                } else if (tableName.equals(LIME.DB_TABLE_PHONETIC) && phonetickeyboardtype.startsWith(LIME.IM_PHONETIC_KEYBOARD_HSU)) {
                    dualKey = HSU_DUALKEY;
                    dualKeyRemap = HSU_DUALKEY_REMAP;
                } else if (keyboardtype.equals(MILESTONE) && isPhysicalKeyboardPressed) {
                    if (tableName.equals(LIME.DB_TABLE_PHONETIC) && phonetickeyboardtype.equals(LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN)) {
                        dualKey = MILESTONE_ETEN_DUALKEY;
                        dualKeyRemap = MILESTONE_ETEN_DUALKEY_REMAP;
                    } else {
                        dualKey = MILESTONE_DUALKEY;
                        dualKeyRemap = MILESTONE_DUALKEY_REMAP;
                    }
                } else if (keyboardtype.equals(MILESTONE2) && isPhysicalKeyboardPressed) {
                    if (tableName.equals(LIME.DB_TABLE_PHONETIC) && phonetickeyboardtype.equals(LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN)) {
                        dualKey = MILESTONE2_ETEN_DUALKEY;
                        dualKeyRemap = MILESTONE2_ETEN_DUALKEY_REMAP;
                    } else {
                        dualKey = MILESTONE2_DUALKEY;
                        dualKeyRemap = MILESTONE2_DUALKEY_REMAP;
                    }
                } else if (keyboardtype.equals(MILESTONE3) && isPhysicalKeyboardPressed) {
                    if (tableName.equals(LIME.DB_TABLE_PHONETIC) && phonetickeyboardtype.equals(LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN)) {
                        dualKey = MILESTONE3_ETEN_DUALKEY;
                        dualKeyRemap = MILESTONE3_ETEN_DUALKEY_REMAP;
                    } else if (tableName.equals(LIME.DB_TABLE_PHONETIC) && phonetickeyboardtype.equals(LIME.DB_TABLE_PHONETIC)) {
                        dualKey = MILESTONE3_BPMF_DUALKEY;
                        dualKeyRemap = MILESTONE3_BPMF_DUALKEY_REMAP;
                    } else {
                        dualKey = MILESTONE3_DUALKEY;
                        dualKeyRemap = MILESTONE3_DUALKEY_REMAP;
                    }
                } else if (keyboardtype.equals("desireZ") && isPhysicalKeyboardPressed) {
                    if (tableName.equals(LIME.DB_TABLE_PHONETIC) && phonetickeyboardtype.equals(LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN)) {
                        dualKey = DESIREZ_ETEN_DUALKEY;
                        dualKeyRemap = DESIREZ_ETEN_DUALKEY_REMAP;
                    } else if (tableName.equals(LIME.DB_TABLE_PHONETIC) && phonetickeyboardtype.equals(LIME.DB_TABLE_PHONETIC)) {
                        dualKey = DESIREZ_BPMF_DUALKEY;
                        dualKeyRemap = DESIREZ_BPMF_DUALKEY_REMAP;
                    } else {
                        dualKey = DESIREZ_DUALKEY;
                        dualKeyRemap = DESIREZ_DUALKEY_REMAP;
                    }
                } else if (keyboardtype.equals("chacha") && isPhysicalKeyboardPressed) {
                    if (tableName.equals(LIME.DB_TABLE_PHONETIC) && phonetickeyboardtype.equals(LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN)) {
                        dualKey = CHACHA_ETEN_DUALKEY;
                        dualKeyRemap = CHACHA_ETEN_DUALKEY_REMAP;
                    } else if (tableName.equals(LIME.DB_TABLE_PHONETIC) && phonetickeyboardtype.equals(LIME.DB_TABLE_PHONETIC)) {
                        dualKey = CHACHA_BPMF_DUALKEY;
                        dualKeyRemap = CHACHA_BPMF_DUALKEY_REMAP;
                    } else {
                        dualKey = CHACHA_DUALKEY;
                        dualKeyRemap = CHACHA_DUALKEY_REMAP;
                    }
                } else if (keyboardtype.equals("xperiapro") && isPhysicalKeyboardPressed) {  //Jeremy '12,4,1
                    if (tableName.equals(LIME.DB_TABLE_PHONETIC) && phonetickeyboardtype.equals(LIME.IM_PHONETIC_KEYBOARD_TYPE_ETEN)) {
                        dualKey = XPERIAPRO_ETEN_DUALKEY;
                        dualKeyRemap = XPERIAPRO_ETEN_DUALKEY_REMAP;
                    } else if (tableName.equals(LIME.DB_TABLE_PHONETIC) && phonetickeyboardtype.equals(LIME.DB_TABLE_PHONETIC)) {
                        // no dual key here
                        dualKey = "";
                        dualKeyRemap = "";
                    } else {
                        dualKey = XPERIAPRO_DUALKEY;
                        dualKeyRemap = XPERIAPRO_DUALKEY_REMAP;
                    }
                } else if (tableName.equals("ez") && !isPhysicalKeyboardPressed) { //jeremy '12,7,5 remap \ to `.
                    dualKey = "\\";
                    dualKeyRemap = "`";
                }

                HashMap<String, String> reMap = new HashMap<>();
                if (DEBUG)
                    Log.i(TAG, "preProcessingForExtraQueryConditions(): dualKey=" + dualKey + " dualKeyRemap=" + dualKeyRemap);
                for (int i = 0; i < dualKey.length(); i++) {
                    String key = dualKey.substring(i, i + 1);
                    String value = dualKeyRemap.substring(i, i + 1);
                    reMap.put(key, value);
                    reMap.put(value, value);
                }
                keysDualMap.put(remaptable, reMap);
            }
            // do real precessing now
            if (keysDualMap.get(remaptable) == null
                    || Objects.requireNonNull(keysDualMap.get(remaptable)).isEmpty()) {
                codeDualMapped = false;
                dualcode = new StringBuilder(code);
            } else {
                codeDualMapped = true;
                HashMap<String, String> reMap = keysDualMap.get(remaptable);
                dualcode = new StringBuilder();
                // testing if code contains dual mapped characters. 
                for (int i = 0; i < code.length(); i++) {
                    assert reMap != null;
                    String c = reMap.get(code.substring(i, i + 1));
                    if (c != null) dualcode.append(c);
                }
                if (DEBUG)
                    Log.i(TAG, "preProcessingForExtraQueryConditions(): dualcode=" + dualcode);


            }
            //Jeremy '11,8,12 if phonetic has tone symbol in the middle do the expanddualcode
            if (!dualcode.toString().equalsIgnoreCase(code)
                    || !code.equalsIgnoreCase(lastCode) // '11,8,18 Jeremy
                    || (tableName.equals(LIME.DB_TABLE_PHONETIC) && code.matches(".+[ 3467].+"))
                    ) {
                return expandDualCode(code, remaptable);
            }
        }
        return null;
    }

    /**
     * Builds a tree structure of all possible dual code variants for a given code.
     * 
     * <p>This method uses a tree-building algorithm to generate all possible code combinations
     * when dual key mapping is enabled. It processes the code character by character, creating
     * new variants at each level by replacing characters with their dual mappings.
     * 
     * <p>Algorithm:
     * <ol>
     *   <li>Starts with the original code at level 0</li>
     *   <li>For each character position (level i), checks if that character has a dual mapping</li>
     *   <li>If dual mapping exists, creates new code variants by replacing the character</li>
     *   <li>Builds variants level by level, checking blacklist cache to skip invalid codes</li>
     *   <li>Stops when no more dual mappings are found or codes are blacklisted</li>
     * </ol>
     * 
     * <p>Example: For code "qwe" with dual mapping q→1, w→2:
     * <ul>
     *   <li>Level 0: ["qwe"]</li>
     *   <li>Level 1: ["qwe", "1we"] (q can map to 1)</li>
     *   <li>Level 2: ["qwe", "1we", "q2e", "12e"] (w can map to 2)</li>
     *   <li>Level 3: ["qwe", "1we", "q2e", "12e"] (e has no dual mapping)</li>
     * </ul>
     * 
     * <p>Blacklist checking:
     * <ul>
     *   <li>Checks if codes are in the blacklist cache (invalid codes that return no results)</li>
     *   <li>Checks prefixes with wildcard (e.g., "ab%") to avoid expanding invalid code prefixes</li>
     *   <li>Skips codes shorter than DUALCODE_NO_CHECK_LIMIT without blacklist check</li>
     * </ul>
     * 
     * <p>Special handling for phonetic table:
     * <ul>
     *   <li>If a code has tone symbols in the middle (e.g., "a3b4"), also adds a no-tone variant</li>
     *   <li>No-tone variants are checked against blacklist before adding</li>
     * </ul>
     * 
     * <p>The resulting set contains all valid code variants that can be queried to find
     * mappings. This enables finding words even when the user types using different
     * key combinations on physical keyboards.
     * 
     * @param code The input code to build dual code variants for
     * @param keytablename The key table name used to look up dual mapping configuration
     * @return HashSet containing all valid dual code variants, including the original code
     */
    private HashSet<String> buildDualCodeList(String code, String keytablename) {

        if (DEBUG)
            Log.i(TAG, "buildDualCodeList(): code:" + code + ", keytablename=" + keytablename);

        HashMap<String, String> codeDualMap = keysDualMap.get(keytablename);
        HashSet<String> treeDualCodeList = new HashSet<>();

        if (codeDualMap != null && !codeDualMap.isEmpty()) {

            //Jeremy '12,6,4 
            SparseArray<List<String>> treemap = new SparseArray<>();
            for (int i = 0; i < code.length(); i++) {
                if (DEBUG)
                    Log.i(TAG, "buildDualCodeList() level : " + i);


                List<String> levelnMap = new LinkedList<>();
                List<String> lastLevelMap;
                if (i == 0) {
                    lastLevelMap = new LinkedList<>();
                    lastLevelMap.add(code);
                } else
                    lastLevelMap = treemap.get(i - 1);

                String c;
                String n;

                if (lastLevelMap == null || (lastLevelMap.isEmpty())) {
                    if (DEBUG)
                        Log.i(TAG, "buildDualCodeList() level : " + i + " ended because last level map is empty");
                    continue;
                }
                if (DEBUG)
                    Log.i(TAG, "buildDualCodeList() level : " + i + " lastlevelmap size = " + lastLevelMap.size());
                for (String entry : lastLevelMap) {
                    if (DEBUG)
                        Log.i(TAG, "buildDualCodeList() level : " + i + ", entry = " + entry);

                    if (entry.length() == 1) c = entry;
                    else
                        c = entry.substring(i, i + 1);


                    boolean codeMapped = false;
                    do {
                        if (DEBUG)
                            Log.i(TAG, "buildDualCodeList() newCode = '" + entry
                                    + "' blacklistKey = '" + cacheKey(entry.substring(0, i + 1) + "%")
                                    + "' blacklistValue = " + blackListCache.get(cacheKey(entry.substring(0, i + 1) + "%")));

                        if (entry.length() == 1 && !levelnMap.contains(entry)) {
                            if (blackListCache.get(cacheKey(entry)) == null)
                                treeDualCodeList.add(entry);
                            levelnMap.add(entry);
                            if (DEBUG)
                                Log.i(TAG, "buildDualCodeList() entry.length()==1 new code = '" + entry
                                        + "' added. treeDualCodeList.size = " + treeDualCodeList.size());
                            codeMapped = true;

                        } else if ((entry.length() > 1 && !levelnMap.contains(entry))
                                && blackListCache.get(cacheKey(entry.substring(0, i + 1) + "%")) == null) {
                            if (blackListCache.get(cacheKey(entry)) == null)
                                treeDualCodeList.add(entry);
                            levelnMap.add(entry);
                            if (DEBUG)
                                Log.i(TAG, "buildDualCodeList() new code = '" + entry
                                        + "' added. treeDualCodeList.size = " + treeDualCodeList.size());
                            codeMapped = true;


                        } else if (codeDualMap.get(c) != null && !Objects.equals(codeDualMap.get(c), c)) {
                            n = codeDualMap.get(c);
                            String newCode = getNewCode(entry, n, i);
                            if (DEBUG) {
                                assert newCode != null;
                                Log.i(TAG, "buildDualCodeList() newCode = '" + newCode
                                                + "' blacklistKey = '" + cacheKey(newCode)
                                                + "' blacklistValue = " + blackListCache.get(cacheKey(newCode))
                                                + "' blacklistKey = '" + cacheKey(newCode.substring(0, i + 1) + "%")
                                                + "' blacklistValue = " + blackListCache.get(cacheKey(newCode.substring(0, i + 1) + "%"))
                                );
                            }

                            assert newCode != null;
                            if (newCode.length() == 1 && !levelnMap.contains(newCode)) {
                                if (blackListCache.get(cacheKey(newCode)) == null)
                                    treeDualCodeList.add(newCode);
                                levelnMap.add(newCode);
                                if (DEBUG)
                                    Log.i(TAG, "buildDualCodeList() newCode.length()==1 treeDualCodeList new code = '" + newCode
                                            + "' added. treeDualCodeList.size = " + treeDualCodeList.size());
                                codeMapped = true;
                            } else if ((newCode.length() > 1 && !levelnMap.contains(newCode))
                                    && blackListCache.get(cacheKey(newCode.substring(0, i + 1) + "%")) == null) {
                                levelnMap.add(newCode);

                                if (blackListCache.get(cacheKey(newCode)) == null)
                                    treeDualCodeList.add(newCode);
                                if (DEBUG)
                                    Log.i(TAG, "buildDualCodeList() treeDualCodeList new code = '" + newCode
                                            + ", c = " + c
                                            + ", n = " + n
                                            + "' added. treeDualCodeList.size = " + treeDualCodeList.size());

                                codeMapped = true;

                            } else if (DEBUG)
                                Log.i(TAG, "buildDualCodeList()  blacklisted code = '" + newCode.substring(0, i + 1) + "%"
                                        + "'");

                            c = n;
                        } else {
                            if (DEBUG)
                                Log.i(TAG, "buildDualCodeList() level : " + i
                                        + " ended. treeDualCodeList.size = " + treeDualCodeList.size());
                            codeMapped = false;
                        }


                    } while (codeMapped);
                    treemap.put(i, levelnMap);


                }
            }


            //Jeremy '11,8,12 added for continuous typing.  
            if (tableName.equals(LIME.DB_TABLE_PHONETIC)) {
                HashSet<String> tempList = new HashSet<>(treeDualCodeList);
                for (String iterator_code : tempList) {
                    if (iterator_code.matches(".+[ 3467].+")) { // regular expression mathes tone in the middle
                        String newCode = iterator_code.replaceAll("[3467 ]", "");
                        //Jeremy '12,6,3 look-up the blacklist cache before add to the list.
                        if (DEBUG)
                            Log.i(TAG, "buildDualCodeList(): processing no tone code :" + newCode);
                        if (!newCode.isEmpty()
                                && !treeDualCodeList.contains(newCode)
                                && !checkBlackList(cacheKey(newCode))) {
                            treeDualCodeList.add(newCode);
                            if (DEBUG)
                                Log.i(TAG, "buildDualCodeList(): no tone code added:" + newCode);


                        }
                    }
                }
            }

        }


        if (DEBUG)
            Log.i(TAG, "buildDualCodeList(): treeDualCodeList.size()=" + treeDualCodeList.size());
        return treeDualCodeList;


    }

    private static String getNewCode(String entry, String n, int i) {
        String newCode;

        if (entry.length() == 1)
            newCode = n;
        else if (i == 0)
            newCode = n + entry.substring(1);
        else if (i == entry.length() - 1)
            newCode = entry.substring(0, entry.length() - 1) + n;
        else
            newCode = entry.substring(0, i) + n
                    + entry.substring(i + 1);
        return newCode;
    }

    /**
     * Jeremy '12,6,4 check black list on code , code + wildcard and reduced code with wildcard
     *
     * @param code blacklist query code
     * @return true if the cod is black listed
     */
    private boolean checkBlackList(String code) {
        boolean isBlacklisted = false;
        if (code.length() < DUALCODE_NO_CHECK_LIMIT) { //code too short, add anyway
            if (DEBUG)
                Log.i(TAG, "buildDualCodeList(): code too short add without check code=" + code);
        } else if (blackListCache.get(cacheKey(code)) != null) { //the code is blacklisted
            isBlacklisted = true;
            if (DEBUG)
                Log.i(TAG, "buildDualCodeList(): black listed code:" + code);
		/*}else if(blackListCache.get(cacheKey(code+"%")) != null){ //the code with wildcard is blacklisted
			if(DEBUG) 
				Log.i(TAG, "buildDualCodeList(): check black list code:"+ code 
					+ ", blackListCache.get(cacheKey(codeToCheck+%))="+blackListCache.get(cacheKey(code+"%")));
			isBlacklisted = true;
			if(DEBUG) 
				Log.i(TAG, "buildDualCodeList(): black listed code:"+ code+"%");*/
        } else {
            for (int i = DUALCODE_NO_CHECK_LIMIT - 1; i <= code.length(); i++) {
                String codeToCheck = code.substring(0, i) + "%";
                if (blackListCache.get(cacheKey(codeToCheck)) != null) {
                    isBlacklisted = true;
                    if (DEBUG)
                        Log.i(TAG, "buildDualCodeList(): black listed code:" + codeToCheck);
                    break;
                }

            }

        }
        return isBlacklisted;
    }


    /**
     * Jeremy '12,6,4 check black list on code , code + wildcard and reduced code with wildcard
     */
    private void removeFromBlackList(String code) {
        if (blackListCache.get(cacheKey(code)) != null)
            blackListCache.remove(cacheKey(code));

        for (int i = DUALCODE_NO_CHECK_LIMIT - 1; i <= code.length(); i++) {
            String codeToCheck = code.substring(0, i) + "%";
            if (blackListCache.get(cacheKey(codeToCheck)) != null)
                blackListCache.remove(cacheKey(codeToCheck));

        }


    }


    private Pair<String, String> expandDualCode(String code, String keytablename) {

        if (DEBUG)
            Log.i(TAG, "expandDualCode() code=" + code + ", keytablename = " + keytablename);

        HashSet<String> dualCodeList = buildDualCodeList(code, keytablename);
        StringBuilder selectClause = new StringBuilder();
        StringBuilder exactMatchClause = new StringBuilder();
        StringBuilder validDualCodeList = new StringBuilder();

        final boolean NOCheckOnExpand = code.length() < DUALCODE_NO_CHECK_LIMIT;
        final boolean searchNoToneCode = tableName.equals(LIME.DB_TABLE_PHONETIC);

        for (String dualcode : dualCodeList) {
            if (DEBUG)
                Log.i(TAG, "expandDualCode(): processing dual code = '" + dualcode + "'" + ". result = " + selectClause);


            String noToneCode = dualcode;
            String codeCol = FIELD_CODE;
            String[] col = {codeCol};

            if (tableName.equals(LIME.DB_TABLE_PHONETIC)) {
                final boolean tonePresent = dualcode.matches(".+[3467 ].*"); // Tone symbols present in any locoation except the first character
                final boolean toneNotLast = dualcode.matches(".+[3467 ].+"); // Tone symbols present in any locoation except the first and last character

                if (searchNoToneCode) { //noToneCode (phonetic combination without tones) is present
                    if (tonePresent) {
                        //LD phrase if tone symbols present but not in last character or in last character but the length > 4 (phonetic combinations never has length >4)
                        if (toneNotLast || (dualcode.length() > 4))
                            noToneCode = dualcode.replaceAll("[3467 ]", "");

                    } else { // no tone symbols present, check noToneCode column
                        codeCol = FIELD_NO_TONE_CODE;
                    }
                } else if (tonePresent && (toneNotLast || (dualcode.length() > 4))) //LD phrase and no noToneCode column present
                    noToneCode = dualcode.replaceAll("[3467 ]", "");
            }
            // do escape code for codes
            String queryCode = dualcode.trim().replaceAll("'", "''");
            String queryNoToneCode = noToneCode.trim().replaceAll("'", "''");


            if (queryCode.isEmpty()) continue;


            if (NOCheckOnExpand) {
                if (!dualcode.equals(code)) {
                    //result = result + " OR " + codeCol + "= '" + queryCode + "'";
                    selectClause.append(" or (").append(expandBetweenSearchClause(codeCol, dualcode)).append(") ");
                    exactMatchClause.append(" or ").append(codeCol).append(" ='").append(queryCode).append("' ");
                }
            } else {
                //Jeremy '11,8, 26 move valid code list building to buildqueryresult to avoid repeat query.
                try {
                    String selectValidCodeClause = codeCol + " = '" + queryCode + "'";
                    if (!dualcode.equals(noToneCode)) { //code with tones. should strip tone symbols and add to the select condition.
                        selectValidCodeClause = FIELD_CODE + " = '" + queryCode + "' OR " + FIELD_NO_TONE_CODE + " = '" + queryNoToneCode + "'";
                    }

                    if (DEBUG)
                        Log.i(TAG, "expandDualCode() selectClause for exactmatch = " + selectValidCodeClause);

                    Cursor cursor = db.query(tableName, col, selectValidCodeClause, null, null, null, null, "1");
                    if (cursor != null) {
                        if (cursor.moveToFirst()) { //fist entry exist, the code is valid.
                            if (DEBUG)
                                Log.i(TAG, "expandDualCode()  code = '" + dualcode + "' is valid code");
                            if (validDualCodeList.length() == 0) validDualCodeList = new StringBuilder(dualcode);
                            else validDualCodeList.append("|").append(dualcode);
                            if (!dualcode.equals(code)) {
                                //result = result + " OR " + codeCol + "= '" + queryCode + "'";
                                selectClause.append(" or (").append(expandBetweenSearchClause(codeCol, dualcode)).append(") ");
                                exactMatchClause.append(" or (").append(codeCol).append(" ='").append(queryCode).append("') ");
                            }
                        } else { //the code is not valid, keep it in the black list cache. Jeremy '12,6,3

                            char[] charray = dualcode.toCharArray();
                            charray[queryCode.length() - 1]++;
                            String nextcode = new String(charray);
                            nextcode = nextcode.replaceAll("'", "''");

                            selectValidCodeClause = codeCol + " > '" + queryCode + "' AND " + codeCol + " < '" + nextcode + "'";

                            if (!dualcode.equals(noToneCode)) { //code with tones. should strip tone symbols and add to the select condition.
                                charray = queryNoToneCode.toCharArray();
                                charray[noToneCode.length() - 1]++;
                                String nextNoToneCode = new String(charray);
                                nextNoToneCode = nextNoToneCode.replaceAll("'", "''");
                                selectValidCodeClause = "(" + codeCol + " > '" + queryCode + "' AND " + codeCol + " < '" + nextcode + "') "
                                        + "OR (" + codeCol + " > '" + queryNoToneCode + "' AND " + codeCol + " < '" + nextNoToneCode + "')";

                            }
                            cursor.close();
                            if (DEBUG)
                                Log.i(TAG, "expandDualCode() dualcode = '" + dualcode + "' noToneCode = '"
                                        + noToneCode + "' selectValidCodeClause for no exact match = " + selectValidCodeClause);


                            cursor = db.query(tableName, col, selectValidCodeClause,
                                    null, null, null, null, "1");


                            if (cursor == null || !cursor.moveToFirst()) { //code* returns no valid records add the code with wildcard to blacklist
                                blackListCache.put(cacheKey(dualcode + "%"), true);
                                // if (DEBUG)
                                Log.i(TAG, " expandDualCode() blackList wildcard code added, code = " + dualcode + "%"
                                        + ", cachekey = :" + cacheKey(dualcode + "%")
                                        + ", black list size = " + blackListCache.size()
                                        + ", blackListCache.get() = " + blackListCache.get(cacheKey(dualcode + "%")));

                            } else { //only add the code to black list
                                blackListCache.put(cacheKey(dualcode), true);
                                cursor.close();
                                if (DEBUG)
                                    Log.i(TAG, " expandDualCode() blackList code added, code = " + dualcode);
                            }


                        }
                    }
                } catch (Exception e) {
                    Log.e(TAG, "Error in database operation", e);
                }

            }
        }

        if (validDualCodeList.toString().isEmpty())
            lastValidDualCodeList = null;
        else
            lastValidDualCodeList = validDualCodeList.toString();

        if (DEBUG)
            Log.i(TAG, "expandDualCode(): result:" + selectClause + " validDualCodeList:" + validDualCodeList);
        return new Pair<>(selectClause.toString(), exactMatchClause.toString());

    }

    /**
     * Jeremy '12,6,3 Build unique cache key for black list cache.
     */

    private String cacheKey(String code) {

        return tableName + "_" + code;
    }

    /**
     * Process search results
     */
    private synchronized List<Mapping> buildQueryResult(String query_code, String codeorig, Cursor cursor, Boolean getAllRecords,
                                                        boolean codesMatchInput) {

        long startTime =0;
        if (DEBUG||probePerformance) {
            startTime = System.currentTimeMillis();
            Log.i(TAG, "buildQueryResult()");
        }


        List<Mapping> result = new ArrayList<>();


        HashSet<String> duplicateCheck = new HashSet<>();
        HashSet<String> validCodeMap = new HashSet<>();  //Jeremy '11,8,26
        int rsize = 0;
        //jeremy '11,8,30 reset lastValidDualCodeList first.
        // The reading line shows these codes instead of the typed keys. After the tones were
        // removed for the lookup they are not what the user typed.
        final boolean buildValidCodeList = codesMatchInput && lastValidDualCodeList == null;

        boolean searchNoToneColumn = tableName.equals(LIME.DB_TABLE_PHONETIC)
                && !query_code.matches(".+[3467 ].*");
        if (DEBUG) Log.i(TAG, "buildQueryResutl(): cursor.getCount()=" + cursor.getCount()
                + ". lastValidDualCodeList = " + lastValidDualCodeList);
        if (cursor.moveToFirst()) {
            int sLimit = mLIMEPref.getSimilarCodeCandidates();
            int sCount=0;
            if(DEBUG)
                Log.i(TAG,"buildQueryResult(): code=" + query_code + ", similar code limit=" + sLimit );

            do {
                String word = getCursorString(cursor,FIELD_WORD);
                //skip if word is null
                if (word == null || word.trim().isEmpty())
                    continue;
                String code = getCursorString(cursor,FIELD_CODE);
                Mapping m = new Mapping();
                m.setCode(code);
                m.setCodeorig(codeorig);
                m.setWord(word);
                m.setId(getCursorString(cursor, FIELD_ID));
                m.setScore(getCursorInt(cursor, FIELD_SCORE));
                m.setBasescore(getCursorInt(cursor, FIELD_BASESCORE));

                //String relatedlist = (betweenSearch)?null: cursor.getString(relatedColumn);

                boolean exactMatch = getCursorString(cursor, FILE_EXACT_MATCH).equals("1"); //Jeremy '15,6,3 new exact match virtual column built in query time.
                //m.setHighLighted((betweenSearch) && !exactMatch);//Jeremy '12,5,30 exact match, not from related list

                //Jeremy 15,6,3 new exact or partial record type
                if (exactMatch)
                    m.setExactMatchToCodeRecord();
                else
                    m.setPartialMatchToCodeRecord();

                //Jeremy '11,8,26 build valid code map
                //jeremy '11,8,30 add limit for valid code words for composing display
                if (buildValidCodeList) {
                    String noToneCode = getCursorString(cursor,FIELD_NO_TONE_CODE);
                    if (searchNoToneColumn && noToneCode != null
                            && noToneCode.trim().length() == query_code.replaceAll("[3467 ]", "").trim().length()
                            && validCodeMap.size() < DUALCODE_COMPOSING_LIMIT)
                        validCodeMap.add(noToneCode);
                    else if (code != null && code.length() == query_code.length())
                        validCodeMap.add(code);
                }


                // 06/Aug/2011 by Art: ignore the result when word == keyToKeyname(code)
                // Only apply to Array IM
                try {
                    if (code != null && code.length() == 1 && tableName.equals(LIME.DB_TABLE_ARRAY)) {
                        if (keyToKeyName(code, tableName, false).equals(m.getWord())) {
                            continue;
                        }
                    }
                } catch (Exception e) {
                    Log.e(TAG, "Error checking keyToKeyname", e);
                }

                if (duplicateCheck.add(m.getWord())) {
                    if(m.isPartialMatchToCodeRecord()) {
                        if(sCount >= sLimit) break;
                        sCount ++;
                    }

                    result.add(m);
                }
                rsize++;
                if(DEBUG)
                    Log.i(TAG,"buildQueryResult():  current code = " + m.getCode() + ", current word =" + m.getWord() +", similar code count=" + sCount + ", record counts" + rsize);
            } while (cursor.moveToNext());


            //Jeremy '11,8,26 build valid code map
            if (buildValidCodeList && !validCodeMap.isEmpty()) {
                StringBuilder sb = new StringBuilder();
                boolean first = true;
                for (String validCode : validCodeMap) {
                    if (DEBUG)
                        Log.i(TAG, "buildQueryResult(): buildValidCodeList: valicode=" + validCode);
                    if (first) {
                        sb.append(validCode);
                        first = false;
                    } else {
                        sb.append("|").append(validCode);
                    }
                }
                lastValidDualCodeList = sb.toString();
            }

        }


        // Add full shaped punctuation symbol to the third place  , and .
        if (query_code.length() == 1) {

            if ((query_code.equals(",") || query_code.equals("<")) && duplicateCheck.add("，")) {
                Mapping temp = new Mapping();
                temp.setCode(query_code);
                temp.setWord("，");
                temp.setChinesePunctuationSymbolRecord();
                if (result.size() > 3)
                    result.add(3, temp);
                else
                    result.add(temp);
            }
            if ((query_code.equals(".") || query_code.equals(">")) && duplicateCheck.add("。")) {
                Mapping temp = new Mapping();
                temp.setCode(query_code);
                temp.setWord("。");
                temp.setChinesePunctuationSymbolRecord();
                if (result.size() > 3)
                    result.add(3, temp);
                else
                    result.add(temp);
            }
        }


        if (!getAllRecords && rsize == Integer.parseInt(INITIAL_RESULT_LIMIT))
            result.add(hasMoreRecordsMark());

        if (DEBUG||probePerformance)
            Log.i(TAG, "buildQueryResult():query_code:" + query_code + " query_code.length:" + query_code.length()
                    + " result.size=" + result.size() + " query size:" + rsize + ", time elapsed = " + (System.currentTimeMillis()-startTime));
        return result;
    }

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
     * @return true if the file has all rows
     */
    public boolean prepareBackup(File targetFile, List<String> tableNames, boolean includeRelated) {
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
                copyRowsToAttachedTarget(LIME.DB_TABLE_RELATED, LIME.DB_TABLE_RELATED, "");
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
        String list = joinSqlList(new ArrayList<>(columns));
        db.execSQL("insert into sourceDB." + target + " (" + list + ") select " + list + " from " + source + where);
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

        holdDBConnection();
        boolean attached = false;
        try {
            db.execSQL("attach database ? as sourceDB", new Object[]{sourceFile.getAbsolutePath()});
            attached = true;
            // The old rows go and the new rows come together, or nothing changes.
            db.beginTransaction();
            try {
                for (String tableName : validTableNames) {
                    if (keepLearned) LearnedWords.save(db, tableName);
                    if (overwriteExisting) {
                        db.delete(tableName, null, null);
                        db.delete(LIME.DB_TABLE_IM, LIME.DB_IM_COLUMN_CODE + "=?", new String[]{tableName});
                    }
                    boolean hasCustom = !LimeDatabaseFile.columns(db, "sourceDB", LIME.DB_TABLE_CUSTOM).isEmpty();
                    importMappingRowsFromAttachedSource(db, tableName, hasCustom ? LIME.DB_TABLE_CUSTOM : tableName);
                    if (keepLearned) LearnedWords.putBack(db, tableName);
                }
                if (!validTableNames.isEmpty()) {
                    importImRowsFromAttachedSource(validTableNames);
                }
                if (validTableNames.contains(LIME.DB_TABLE_PHONETIC)) fitPhoneticLayoutToType();
                if (includeRelated) {
                    RelatedImport.run(db, mContext, keepUnusedRelated);
                }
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
        createCodeIndexes(validTableNames);

        if (validTableNames.contains(LIME.DB_TABLE_PHONETIC)) {
            repairPhoneticKeyboardType(); // The file can name the layout of 倚天 or 許氏.
            mLIMEPref.resetStartupConfigVersion();
        }
        if (blackListCache != null) blackListCache.clear();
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
     */
    private static void createCodeIndexes(List<String> tables) {
        for (String table : tables) {
            try {
                ensureCodeIndex(db, table);
            } catch (RuntimeException e) {
                Log.e(TAG, "Creating the index of " + table + " failed", e);
            }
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
            if (rows.isEmpty() || !LIME.DB_TABLE_PHONETIC.equals(rows.get(0).getKeyboard())) return;
            db.beginTransaction();
            try {
                fitPhoneticLayoutToType();
                db.setTransactionSuccessful();
            } finally {
                db.endTransaction();
            }
            mLIMEPref.resetStartupConfigVersion();
        } catch (android.database.SQLException e) {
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
        if (importThread == null) return;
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


    private boolean isLimeTextComment(String line, boolean escapedFormat) {
        String trimmed = line.trim();
        if (!trimmed.startsWith("#")) return false;
        if (!trimmed.startsWith("#|")) return true;
        List<String> fields = splitEscapedFields(trimmed, "|", escapedFormat);
        if (fields.size() < 2 || fields.size() > 4 || !"#".equals(fields.get(0))
                || fields.get(1).trim().isEmpty()) return true;
        try {
            for (int i = 2; i < fields.size(); i++) Integer.parseInt(fields.get(i).trim());
            return false;
        } catch (NumberFormatException e) {
            return true;
        }
    }

    /** A `#|` line must not choose the delimiter of a file whose other rows have no `|`. */
    private void removeHashLinesUnlessPipeFile(List<String> sample) {
        int withPipe = 0, withoutPipe = 0;
        for (String line : sample) {
            String text = line.trim();
            if (text.startsWith("#") || text.startsWith("@") || text.startsWith("%")) continue;
            if (text.indexOf('|') >= 0) withPipe++; else withoutPipe++;
        }
        if (withoutPipe <= withPipe) return;
        for (int i = sample.size() - 1; i >= 0; i--) {
            if (sample.get(i).trim().startsWith("#")) sample.remove(i);
        }
    }

    private boolean isSoleUnescapedLimePipeRow(List<String> sample) {
        if (sample.size() != 3
                || !"%chardef begin".equals(sample.get(0).trim())
                || !"%chardef end".equals(sample.get(2).trim())) return false;

        String line = sample.get(1);
        if (line.indexOf(' ') >= 0 || line.indexOf(',') >= 0 || line.indexOf('\t') >= 0
                || line.indexOf('\\') >= 0 || line.trim().startsWith("@")) return false;

        List<String> fields = splitEscapedFields(line, "|", false);
        if (fields.size() < 2 || fields.size() > 4) return false;
        String code = fields.get(0).trim();
        if (code.isEmpty() || fields.get(1).trim().isEmpty()) return false;
        String lowerCode = code.toLowerCase(Locale.US);
        if ("%version".equals(lowerCode) || "%cname".equals(lowerCode)
                || "%selkey".equals(lowerCode) || "%endkey".equals(lowerCode)
                || "%limeendkey".equals(lowerCode) || "%spacestyle".equals(lowerCode)) return false;
        try {
            for (int i = 2; i < fields.size(); i++) Integer.parseInt(fields.get(i).trim());
            return true;
        } catch (NumberFormatException e) {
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
                    boolean hasLimeTextV2Header = false;
                    boolean sampleTruncated = false;
                    while ((line = buf.readLine()) != null
                            && !isCinFormat) {
                        if (line.trim().isEmpty()) {
                            continue;
                        }
                        if (isLimeTextComment(line, false)) {
                            continue;
                        }
                        // Only a header written with `|` says that the file is delimited by `|`.
                        List<String> headerParts = splitEscapedFields(line.trim(), "|", false);
                        if (headerParts.size() >= 2
                                && "@format@".equalsIgnoreCase(headerParts.get(0).trim())) {
                            hasLimeTextV2Header = "lime-text-v2".equalsIgnoreCase(headerParts.get(1).trim());
                        }
                        templist.add(line);
                        if (line.trim().startsWith("#")) continue; // does not count to the sample size
                        if (i >= maxLinesToProcess) {
                            sampleTruncated = true;
                            break;
                        } else {
                            i++;
                        }
                    }
                    removeHashLinesUnlessPipeFile(templist);
                    delimiter_symbol = hasLimeTextV2Header ? "|" : identifyDelimiter(templist);
                    if (!isCinFormat && !hasLimeTextV2Header
                            && !sampleTruncated && " ".equals(delimiter_symbol)
                            && isSoleUnescapedLimePipeRow(templist)) {
                        delimiter_symbol = "|";
                    }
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
                holdDBConnection();
                db.beginTransaction();

                try {
                    boolean keep = keepLearned && !isRelatedTable;
                    if (keep) LearnedWords.save(db, table);
                    // The old words go in the same transaction as the new ones come.
                    db.delete(table, null, null);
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
                        // A `#` line is a mapping only in a file delimited by `|`.
                        if (!isCinFormat && line.trim().startsWith("#")
                                && (!"|".equals(delimiter_symbol) || isLimeTextComment(line, escapedFormat))) {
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
                    db.setTransactionSuccessful();
                } catch (Exception e) {
                    failure = e;
                } finally {
                    if (DEBUG) Log.i(TAG, "loadfile(): main import loop final section");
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
                    createCodeIndexes(Collections.singletonList(table));
                    if (blackListCache != null) blackListCache.clear();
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
        if (DEBUG||probePerformance) {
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

        if (DEBUG||probePerformance) {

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
    public synchronized void resetImConfig(String im) {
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
    public synchronized void removeImConfig(String imCode, String field) {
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
    public synchronized void setImConfig(String imCode, String field, String value) {
        //Jeremy '12,4,17 !checkDBConnection() when db is restoring or replaced.
        if (checkDBConnection()) return;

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
    public synchronized void setIMConfigKeyboard(String imCode, String desc, String keyboardCode) {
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
        // that never opened settings (mirrors emoji's checkEmojiDB()).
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
     * through the integrated emoji tables in the main LIME database.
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
        return queryEmojiFts(candidate, buildEmojiCandidateQueries(candidate), limit);
    }

    public List<Mapping> searchEmoji(String queryText, EmojiLocale locale, int limit) {
        return queryEmojiFts(queryText, Collections.singletonList(buildEmojiPanelSearchQuery(queryText)), limit);
    }

    public List<Mapping> loadRecentEmoji(int limit) {
        List<Mapping> output = new LinkedList<>();
        if (checkDBConnection()) {
            return output;
        }
        checkEmojiDB();
        int safeLimit = limit > 0 ? limit : 32;
        String sql = "SELECT d.value FROM " + EMOJI_TABLE_USER + " u " +
                "JOIN " + EMOJI_TABLE_DATA + " d ON d.value = u.value " +
                "WHERE u.last_used IS NOT NULL " +
                "ORDER BY u.last_used DESC, u.use_count DESC, d.sort_order ASC LIMIT ?";
        try (Cursor cursor = db.rawQuery(sql, new String[]{String.valueOf(safeLimit)})) {
            while (cursor != null && cursor.moveToNext()) {
                String word = cursor.getString(0);
                if (word != null && !word.isEmpty()) {
                    Mapping mapping = new Mapping();
                    mapping.setCode("");
                    mapping.setWord(word);
                    mapping.setEmojiRecord();
                    output.add(mapping);
                }
            }
        } catch (Exception e) {
            Log.e(TAG, "Error loading recent emoji", e);
        }
        return output;
    }

    public List<List<String>> loadEmojiCategoryPages() {
        List<List<String>> pages = new ArrayList<>();
        String[] groupOrder = new String[]{
                "Smileys & Emotion",
                "People & Body",
                "Animals & Nature",
                "Food & Drink",
                "Travel & Places",
                "Activities",
                "Objects",
                "Symbols",
                "Flags"
        };
        if (checkDBConnection()) {
            return pages;
        }
        checkEmojiDB();
        String sql = "SELECT value FROM " + EMOJI_TABLE_DATA +
                " WHERE group_name = ? ORDER BY sort_order ASC";
        for (String group : groupOrder) {
            List<String> values = new ArrayList<>();
            try (Cursor cursor = db.rawQuery(sql, new String[]{group})) {
                while (cursor != null && cursor.moveToNext()) {
                    String value = cursor.getString(0);
                    if (value != null && !value.isEmpty()) {
                        values.add(value);
                    }
                }
            } catch (Exception e) {
                Log.e(TAG, "Error loading emoji category: " + group, e);
            }
            pages.add(values);
        }
        return pages;
    }

    /** The results of the first query, then those of the next one, until there are enough. No emoji two times. */
    private List<Mapping> queryEmojiFts(String sourceCode, List<String> queries, int limit) {
        List<Mapping> output = new LinkedList<>();
        if (queries.isEmpty() || queries.get(0).isEmpty()) {
            return output;
        }
        if (checkDBConnection()) {
            return output;
        }
        checkEmojiDB();
        int safeLimit = limit > 0 ? limit : 8;
        String sql = "SELECT d.value FROM " + EMOJI_TABLE_FTS + " f " +
                "JOIN " + EMOJI_TABLE_DATA + " d ON d.rowid = f.rowid " +
                "LEFT JOIN " + EMOJI_TABLE_USER + " u ON u.value = d.value " +
                "WHERE " + EMOJI_TABLE_FTS + " MATCH ? " +
                "ORDER BY (u.last_used IS NULL), u.last_used DESC, d.sort_order ASC LIMIT ?";
        Set<String> seen = new HashSet<>();
        for (String query : queries) {
            if (output.size() >= safeLimit) {
                break;
            }
            try (Cursor cursor = db.rawQuery(sql, new String[]{query, String.valueOf(safeLimit)})) {
                while (cursor != null && output.size() < safeLimit && cursor.moveToNext()) {
                    String word = cursor.getString(0);
                    if (word != null && !word.isEmpty() && seen.add(word)) {
                        Mapping mapping = new Mapping();
                        mapping.setCode(sourceCode == null ? "" : sourceCode);
                        mapping.setWord(word);
                        mapping.setEmojiRecord();
                        output.add(mapping);
                    }
                }
            } catch (Exception e) {
                Log.e(TAG, "Error querying emoji FTS", e);
            }
        }
        return output;
    }

    public void recordEmojiUsage(String value, long timestampSeconds) {
        if (value == null || value.isEmpty() || checkDBConnection()) {
            return;
        }
        ensureEmojiTables();
        try {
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
        }
    }

    public void createEmojiTablesForTest(boolean forceRecreate) {
        if (checkDBConnection()) {
            return;
        }
        createEmojiTables(db, forceRecreate);
    }

    public void replaceEmojiDataForTest(List<EmojiDataRow> rows, String emojiVersion) {
        if (checkDBConnection()) {
            return;
        }
        ensureEmojiTables();
        db.beginTransaction();
        try {
            clearEmojiBaseData(db);
            insertEmojiRows(db, rows);
            rebuildEmojiFts(db);
            db.delete(LIME.DB_TABLE_IM, LIME.DB_IM_COLUMN_CODE + "=?", new String[]{"emoji"});
            insertEmojiMetadata(db, emojiVersion, rows.size());
            db.execSQL("DELETE FROM " + EMOJI_TABLE_USER + " WHERE value NOT IN (SELECT value FROM " + EMOJI_TABLE_DATA + ")");
            db.setTransactionSuccessful();
        } finally {
            db.endTransaction();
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

    private void ensureEmojiTables() {
        createEmojiTables(db, false);
    }

    private void refreshEmojiDataIfNeeded() {
        if (checkDBConnection()) {
            return;
        }
        ensureEmojiTables();
        if (isEmojiDataCurrent()) {
            return;
        }

        File importFile = new File(mContext.getCacheDir(), "emoji_import.db");
        try (InputStream inputStream = mContext.getResources().openRawResource(R.raw.emoji)) {
            LIMEUtilities.copyRAWFile(inputStream, importFile);
            if (!tableExists(importFile.getAbsolutePath(), EMOJI_TABLE_DATA)) {
                Log.w(TAG, "Bundled emoji.db does not contain emoji_data; keeping existing emoji data");
                return;
            }
            importEmojiData(importFile);
        } catch (Exception e) {
            Log.e(TAG, "Error refreshing emoji data", e);
        } finally {
            if (importFile.exists() && !importFile.delete()) {
                Log.w(TAG, "Failed to delete temporary emoji import database");
            }
            File legacyEmojiDb = mContext.getDatabasePath("emoji.db");
            if (legacyEmojiDb.exists() && !legacyEmojiDb.delete()) {
                Log.w(TAG, "Failed to delete legacy standalone emoji database");
            }
        }
    }

    private boolean isEmojiDataCurrent() {
        if (!hasEmojiDataRows()) {
            return false;
        }
        try (Cursor cursor = db.rawQuery(
                "SELECT desc FROM " + LIME.DB_TABLE_IM + " WHERE code=? AND title=?",
                new String[]{"emoji", "version"})) {
            return cursor != null && cursor.moveToFirst() && EMOJI_DATA_VERSION.equals(cursor.getString(0));
        } catch (Exception e) {
            Log.e(TAG, "Error checking emoji data version", e);
            return false;
        }
    }

    private boolean hasEmojiDataRows() {
        return hasEmojiDataRows(db);
    }

    private static boolean hasEmojiDataRows(SQLiteDatabase targetDb) {
        try (Cursor cursor = targetDb.rawQuery("SELECT COUNT(*) FROM " + EMOJI_TABLE_DATA, null)) {
            return cursor != null && cursor.moveToFirst() && cursor.getInt(0) > 0;
        } catch (Exception e) {
            Log.e(TAG, "Error checking emoji data row count", e);
            return false;
        }
    }

    private void importEmojiData(File importFile) {
        String attachedPath = quoteSqlString(importFile.getAbsolutePath());
        db.execSQL("ATTACH DATABASE " + attachedPath + " AS emoji_src");
        try {
            db.beginTransaction();
            try {
                clearEmojiBaseData(db);
                db.execSQL("INSERT INTO " + EMOJI_TABLE_DATA + " " +
                        "(value, cp, group_name, subgroup, sort_order, name_en, name_tw, tags_en, tags_tw, version) " +
                        "SELECT value, cp, group_name, subgroup, sort_order, name_en, name_tw, tags_en, tags_tw, version " +
                        "FROM emoji_src." + EMOJI_TABLE_DATA);
                rebuildEmojiFts(db);
                db.execSQL("INSERT INTO " + LIME.DB_TABLE_IM + " " +
                        "(code, title, desc, keyboard, disable, selkey, endkey, spacestyle) " +
                        "SELECT code, title, desc, keyboard, disable, selkey, endkey, spacestyle " +
                        "FROM emoji_src." + LIME.DB_TABLE_IM + " WHERE code='emoji'");
                db.execSQL("DELETE FROM " + EMOJI_TABLE_USER + " WHERE value NOT IN (SELECT value FROM " + EMOJI_TABLE_DATA + ")");
                db.setTransactionSuccessful();
            } finally {
                db.endTransaction();
            }
        } finally {
            try {
                db.execSQL("DETACH DATABASE emoji_src");
            } catch (Exception e) {
                Log.w(TAG, "Error detaching emoji import database", e);
            }
        }
    }

    // ---------------------------------------------------------------------------------
    // Scored English dictionary (docs/ENG_AUTO_COMPLETION.md "Scored Dictionary (Android)")
    //
    // Replaces the legacy fts3(word) dictionary with a plain indexed scored table
    // dictionary(word, basescore, score). Self-versioned via im(code='dictionary',
    // title='version') — checked on every open in ensureCurrentDatabase(), NOT via
    // lime.db user_version (which stays 104). Mirrors the emoji payload mechanism above.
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

        File importFile = new File(mContext.getCacheDir(), "dictionary_import.db");
        try (InputStream inputStream = mContext.getResources().openRawResource(R.raw.dictionary)) {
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
     * Safe to call from any thread; guarded by checkDBConnection() like other writes.
     */
    public synchronized void recordEnglishUsage(String word) {
        if (word == null || word.trim().isEmpty()) return;
        if (checkDBConnection()) return;
        try {
            db.execSQL("UPDATE " + DICTIONARY_TABLE + " SET score = score + 1 WHERE word = ?",
                    new Object[]{word});
        } catch (Exception e) {
            Log.e(TAG, "Error recording English usage for: " + word, e);
        }
    }

    private static void createEmojiTables(SQLiteDatabase targetDb, boolean forceRecreate) {
        if (forceRecreate) {
            dropEmojiFtsTable(targetDb);
            targetDb.execSQL("DROP TABLE IF EXISTS " + EMOJI_TABLE_USER);
            targetDb.execSQL("DROP TABLE IF EXISTS " + EMOJI_TABLE_DATA);
        }
        targetDb.execSQL("CREATE TABLE IF NOT EXISTS " + EMOJI_TABLE_DATA + " (" +
                "value TEXT PRIMARY KEY, " +
                "cp TEXT NOT NULL, " +
                "group_name TEXT NOT NULL, " +
                "subgroup TEXT NOT NULL, " +
                "sort_order INTEGER NOT NULL, " +
                "name_en TEXT, " +
                "name_tw TEXT, " +
                "tags_en TEXT, " +
                "tags_tw TEXT, " +
                "version REAL NOT NULL)");
        targetDb.execSQL("CREATE INDEX IF NOT EXISTS idx_emoji_group ON " + EMOJI_TABLE_DATA + "(group_name, sort_order)");
        boolean recreatedEmojiFts = false;
        if (!tableExists(targetDb, EMOJI_TABLE_FTS) || !isEmojiFtsTableUsable(targetDb)) {
            dropEmojiFtsTable(targetDb);
            createEmojiFtsTable(targetDb);
            recreatedEmojiFts = true;
        }
        targetDb.execSQL("CREATE TABLE IF NOT EXISTS " + EMOJI_TABLE_USER + " (" +
                "value TEXT PRIMARY KEY REFERENCES " + EMOJI_TABLE_DATA + "(value), " +
                "last_used INTEGER, " +
                "use_count INTEGER NOT NULL DEFAULT 0)");
        if (recreatedEmojiFts && hasEmojiDataRows(targetDb)) {
            rebuildEmojiFts(targetDb);
        }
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
    public synchronized void ensureStandardIMKeyMetadata(String table) {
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

    private static boolean isEmojiFtsTableUsable(SQLiteDatabase targetDb) {
        try (Cursor cursor = targetDb.rawQuery("SELECT rowid FROM " + EMOJI_TABLE_FTS + " LIMIT 0", null)) {
            return cursor != null;
        } catch (SQLiteException e) {
            Log.w(TAG, "Existing emoji FTS table is unusable; recreating", e);
            return false;
        }
    }

    private static void createEmojiFtsTable(SQLiteDatabase targetDb) {
        createEmojiFts4Table(targetDb);
    }

    private static void createEmojiFts4Table(SQLiteDatabase targetDb) {
        try {
            targetDb.execSQL("CREATE VIRTUAL TABLE " + EMOJI_TABLE_FTS + " USING fts4(" +
                    "name_en, name_tw, tags_en, tags_tw, " +
                    "tokenize=unicode61 \"remove_diacritics=1\", " +
                    "content=" + EMOJI_TABLE_DATA + ")");
        } catch (SQLiteException fts4Error) {
            String message = fts4Error.getMessage();
            if (message == null || !message.contains("already exists")) {
                throw fts4Error;
            }
            Log.w(TAG, "Removing residual emoji FTS schema before retrying FTS4 fallback", fts4Error);
            dropEmojiFtsSchemaRows(targetDb);
            targetDb.execSQL("CREATE VIRTUAL TABLE " + EMOJI_TABLE_FTS + " USING fts4(" +
                    "name_en, name_tw, tags_en, tags_tw, " +
                    "tokenize=unicode61 \"remove_diacritics=1\", " +
                    "content=" + EMOJI_TABLE_DATA + ")");
        }
    }

    private static void dropEmojiFtsTable(SQLiteDatabase targetDb) {
        SQLiteException dropError = null;
        try {
            targetDb.execSQL("DROP TABLE IF EXISTS " + EMOJI_TABLE_FTS);
        } catch (SQLiteException e) {
            dropError = e;
            Log.w(TAG, "DROP TABLE failed while cleaning emoji FTS", e);
        }
        if (!emojiFtsSchemaRowsExist(targetDb)) {
            if (dropError != null) {
                throw dropError;
            }
            return;
        }
        Log.w(TAG, "Removing residual emoji FTS schema before recreating FTS4 table");
        dropEmojiFtsSchemaRows(targetDb);
    }

    private static boolean emojiFtsSchemaRowsExist(SQLiteDatabase targetDb) {
        try (Cursor cursor = targetDb.rawQuery(
                "SELECT 1 FROM sqlite_master WHERE name = ? OR tbl_name = ? OR name LIKE ? LIMIT 1",
                new String[]{EMOJI_TABLE_FTS, EMOJI_TABLE_FTS, EMOJI_TABLE_FTS + "_%"})) {
            return cursor != null && cursor.moveToFirst();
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
        try (SQLiteDatabase restoredDb = LimeDatabaseFile.open(databaseFile);
             Cursor cursor = restoredDb.rawQuery(
                     "SELECT sql FROM sqlite_master WHERE name = ?", new String[]{EMOJI_TABLE_FTS})) {
            if (cursor.moveToFirst() && cursor.getString(0) != null
                    && cursor.getString(0).toLowerCase(Locale.ROOT).contains("using fts5")) {
                dropEmojiFtsSchemaRows(restoredDb);
            }
        }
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

    private static void clearEmojiBaseData(SQLiteDatabase targetDb) {
        targetDb.delete(EMOJI_TABLE_DATA, null, null);
        targetDb.delete(LIME.DB_TABLE_IM, LIME.DB_IM_COLUMN_CODE + "=?", new String[]{"emoji"});
    }

    private static void insertEmojiRows(SQLiteDatabase targetDb, List<EmojiDataRow> rows) {
        for (EmojiDataRow row : rows) {
            ContentValues cv = new ContentValues();
            cv.put("value", row.value);
            cv.put("cp", row.cp);
            cv.put("group_name", row.groupName);
            cv.put("subgroup", row.subgroup);
            cv.put("sort_order", row.sortOrder);
            cv.put("name_en", row.nameEn);
            cv.put("name_tw", row.nameTw);
            cv.put("tags_en", row.tagsEn);
            cv.put("tags_tw", row.tagsTw);
            cv.put("version", row.version);
            targetDb.insertWithOnConflict(EMOJI_TABLE_DATA, null, cv, SQLiteDatabase.CONFLICT_REPLACE);
        }
    }

    private static void rebuildEmojiFts(SQLiteDatabase targetDb) {
        targetDb.execSQL("INSERT INTO " + EMOJI_TABLE_FTS + "(" + EMOJI_TABLE_FTS + ") VALUES('rebuild')");
    }

    private static void insertEmojiMetadata(SQLiteDatabase targetDb, String emojiVersion, int amount) {
        insertEmojiMetadataRow(targetDb, "version", emojiVersion);
        insertEmojiMetadataRow(targetDb, "name", "Emoji " + emojiVersion + " Dataset");
        insertEmojiMetadataRow(targetDb, "source", "emoji.db");
        insertEmojiMetadataRow(targetDb, "amount", String.valueOf(amount));
        insertEmojiMetadataRow(targetDb, "import", String.valueOf(System.currentTimeMillis() / 1000L));
    }

    private static void insertEmojiMetadataRow(SQLiteDatabase targetDb, String title, String desc) {
        ContentValues cv = new ContentValues();
        cv.put("code", "emoji");
        cv.put("title", title);
        cv.put("desc", desc);
        cv.put("keyboard", "");
        cv.put("disable", "");
        cv.put("selkey", "");
        cv.put("endkey", "");
        cv.put("spacestyle", "");
        targetDb.insert(LIME.DB_TABLE_IM, null, cv);
    }

    private static String buildEmojiPanelSearchQuery(String input) {
        List<String> tokens = sanitizedEmojiTokens(input);
        StringBuilder builder = new StringBuilder();
        for (String token : tokens) {
            if (builder.length() > 0) {
                builder.append(' ');
            }
            // Two or more words must all match, and a list with OR has no place in that.
            builder.append(tokens.size() == 1 ? wholeEmojiWord(token) : token + "*");
        }
        return builder.toString();
    }

    /** The query for the whole word and, for a longer Chinese word, the one for its first character. */
    private static List<String> buildEmojiCandidateQueries(String input) {
        StringBuilder whole = new StringBuilder(), first = new StringBuilder();
        for (String token : sanitizedEmojiTokens(input)) {
            if (isSingleAsciiAlphabeticToken(token)) {
                continue;
            }
            appendEmojiQueryTerm(whole, wholeEmojiWord(token));
            String firstCjk = firstCjkCharacter(token);
            if (firstCjk != null && !firstCjk.equals(token)) {
                appendEmojiQueryTerm(first, firstCjk + "*");
            }
        }
        List<String> queries = new ArrayList<>();
        if (whole.length() > 0) {
            queries.add(whole.toString());
        }
        if (first.length() > 0) {
            queries.add(first.toString());
        }
        return queries;
    }

    /**
     * The words that begin with the token and, for a longer Chinese word, the names that are exactly the token: 韓國
     * finds 🇰🇷, but 大 does not find it through 大韓民國.
     */
    private static String wholeEmojiWord(String token) {
        String firstCjk = firstCjkCharacter(token);
        boolean hasNames = firstCjk != null && !firstCjk.equals(token);
        return hasNames ? token + "* OR " + EMOJI_NAME_MARK + token : token + "*";
    }

    /** The words of the input. emoji.db writes only 台 and 秘, so 臺 and 祕 become those. */
    private static List<String> sanitizedEmojiTokens(String input) {
        List<String> tokens = new ArrayList<>();
        String trimmed = input == null ? "" : input.trim();
        if (trimmed.isEmpty()) {
            return tokens;
        }
        for (String rawPart : trimmed.split("\\s+")) {
            String token = rawPart.replaceAll("[^\\p{L}\\p{N}_]+", "").replace('臺', '台').replace('祕', '秘');
            if (token.isEmpty()) {
                continue;
            }
            tokens.add(token);
        }
        return tokens;
    }

    private static void appendEmojiQueryTerm(StringBuilder builder, String term) {
        if (builder.length() > 0) {
            builder.append(" OR ");
        }
        builder.append(term);
    }

    public static String buildEmojiPanelSearchQueryForTest(String input) {
        return buildEmojiPanelSearchQuery(input);
    }

    public static List<String> buildEmojiCandidateQueriesForTest(String input) {
        return buildEmojiCandidateQueries(input);
    }

    private static boolean isSingleAsciiAlphabeticToken(String token) {
        if (token.length() != 1) {
            return false;
        }
        char value = token.charAt(0);
        return (value >= 'A' && value <= 'Z') || (value >= 'a' && value <= 'z');
    }

    private static String firstCjkCharacter(String token) {
        if (token == null || token.isEmpty()) {
            return null;
        }
        int codePoint = token.codePointAt(0);
        if (!isCjkCodePoint(codePoint)) {
            return null;
        }
        return new String(Character.toChars(codePoint));
    }

    private static boolean isCjkCodePoint(int codePoint) {
        return (codePoint >= 0x3400 && codePoint <= 0x4DBF)
                || (codePoint >= 0x4E00 && codePoint <= 0x9FFF)
                || (codePoint >= 0xF900 && codePoint <= 0xFAFF)
                || (codePoint >= 0x20000 && codePoint <= 0x2A6DF)
                || (codePoint >= 0x2A700 && codePoint <= 0x2B73F)
                || (codePoint >= 0x2B740 && codePoint <= 0x2B81F)
                || (codePoint >= 0x2B820 && codePoint <= 0x2CEAF)
                || (codePoint >= 0x2CEB0 && codePoint <= 0x2EBEF)
                || (codePoint >= 0x30000 && codePoint <= 0x3134F);
    }

    private static String quoteSqlString(String value) {
        return "'" + value.replace("'", "''") + "'";
    }

    /**
     * Converts between Traditional and Simplified Chinese.
     * 
     * <p>This method uses the han converter database to perform conversion
     * based on the specified option. The han database is automatically
     * initialized if needed.
     * 
     * @param input The Chinese text to convert
     * @param hanOption The conversion option (see LIME constants for options)
     * @return The converted text
     */
    public String hanConvert(String input, int hanOption) {
        checkHanDB();
        return hanConverter.convert(input, hanOption);
    }

    /**
     * Gets the base frequency score for a word from the han converter database.
     * 
     * <p>This score represents the frequency of the word in the han converter
     * database and is used as a basescore when loading mapping files.
     * 
     * @param input The word to get the base score for
     * @return The base score, or 0 if not found
     */
    public int getBaseScore(String input) {
        checkHanDB();
        return hanConverter.getBaseScore(input);

    }

    private void checkEmojiDB() {
        refreshEmojiDataIfNeeded();
    }

    private void checkHanDB() {
        if (hanConverter == null) {

            SQLiteDatabase.deleteDatabase(mContext.getDatabasePath("hanconvert.db"));   // before 2011
            synchronized (LimeHanConverter.class) {
                // Once in each process, so the table of an updated LIME is always used.
                if (!hanDBIsCurrent || !mContext.getDatabasePath("hanconvertv2.db").exists()) copyHanDB();
            }
            hanConverter = new LimeHanConverter(mContext);
        }
    }

    /**
     * Deletes the old file first. A -wal or -journal file of a stopped process would damage the new table, and a
     * connection of the other LimeDB that is still open keeps reading the old file.
     */
    private void copyHanDB() {
        File hanDBFile = mContext.getDatabasePath("hanconvertv2.db");
        SQLiteDatabase.deleteDatabase(hanDBFile);
        LIMEUtilities.copyRAWFile(mContext.getResources().openRawResource(R.raw.hanconvertv2), hanDBFile);
        hanDBIsCurrent = true;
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
        if (checkDBConnection()) return -1;
        if (!isValidTableName(table)) {
            Log.e(TAG, "addRecord(): Invalid table name: " + table);
            return -1;
        }
        try {
            return db.insert(table, null, values);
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
        if (checkDBConnection()) return -1;
        
        if (!isValidTableName(table)) {
            Log.e(TAG, "deleteRecord(): Invalid table name: " + table);
            return -1;
        }
        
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



    /**
     * Gets IM records filtered by code and/or configEntry.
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
                null, query,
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
        try (Cursor cursor = db.query(table, null, "ifnull(" + LIME.DB_COLUMN_WORD + ", '') <> ''",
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
                null, query,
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
    }

    /**
     * Releases the database connection hold.
     * 
     * <p>Allows normal database operations to resume after maintenance is complete.
     */
    public void unHoldDBConnection() {
        databaseOnHold = false;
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
        if (checkDBConnection()) return 0;
        if (table == null || table.isEmpty() || !isValidTableName(table)) {
            Log.e(TAG, "restoreUserRecords(): Invalid table name: " + table);
            return 0;
        }
        db.beginTransaction();
        try {
            int count = LearnedWords.putBack(db, table);
            db.setTransactionSuccessful();
            if (blackListCache != null) blackListCache.clear();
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
        replaceDatabase(live -> LimeDatabaseFile.replace(copy, live));
    }

    private interface Replacement {
        void run(File live) throws IOException;
    }

    private void replaceDatabase(Replacement replacement) throws IOException {
        waitForTextImport();
        // The hold stays until the new file is open, so that the keyboard does not open it in between.
        boolean opened = false;
        holdDBConnection();
        try {
            close();
            replacement.run(mContext.getDatabasePath(LIME.DATABASE_NAME));
        } finally {
            try {
                opened = openDBConnection(true);
            } finally {
                unHoldDBConnection();
            }
        }
        if (!opened) throw new LimeFileException(R.string.error_restore_not_opened, "cannot open the new database");
        ensureCurrentDatabase();
    }

    /** True if LIME had to start with the default database, and the user has not seen that yet. */
    public static boolean hasDamageNotice(Context context) {
        return LimeDatabaseFile.damageNotice(context).exists();
    }

    /** The message about it, or 0. */
    public static int damageNoticeText(Context context) {
        return LimeDatabaseFile.damageNoticeText(context);
    }

    /** The user has seen it. */
    public static void clearDamageNotice(Context context) {
        LimeDatabaseFile.clearDamageNotice(context);
    }

    /**
     * Resets all LIME settings to factory defaults.
     * 
     * <p>This method:
     * <ul>
     *   <li>Replaces the main database with the one from the raw resource</li>
     *   <li>Refreshes integrated emoji tables from raw resource</li>
     *   <li>Closes and deletes the han converter database, then restores from raw resource</li>
     *   <li>Reopens database connections</li>
     * </ul>
     * 
     * <p>This is a destructive operation that will erase all user data including
     * learned mappings and related phrases.
     */
    public void restoredToDefault(){
        if(DEBUG)
            Log.i(TAG,"restoredToDefault");

        try {
            replaceDatabase(live -> LimeDatabaseFile.installDefault(mContext, live));
        } catch (IOException e) {
            throw new LimeFileException(R.string.error_restore_failed, "cannot install the default database", e);
        }

        if(hanConverter != null)
            hanConverter.close();

        hanConverter = null;
        synchronized (LimeHanConverter.class) {
            copyHanDB();
        }
        hanConverter = new LimeHanConverter(mContext);

    }
}

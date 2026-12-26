package org.limeime.limedb;

import android.database.Cursor;

import org.limeime.global.LIME;
import org.sqlite.database.sqlite.SQLiteDatabase;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * The tables that LIME and DIME have in common: 注音, 倉頡 and 行列. LIME 7 offers one file of each. If an older table is installed, the user
 * can update it with one tap, and then the rows and the settings of the user stay. The files come from scripts/build_lime7_db.py.
 */
public final class SharedTables {
    /** What {@link #updateOf} finds */
    public static final int NONE = 0, OLDER = 1, OLDER_WITH_PHRASES = 2;

    private static final Map<String, SharedTables> ALL = new HashMap<>();

    static {
        // A new version: the present one goes into the older ones.
        ALL.put(LIME.DB_TABLE_CJ, new SharedTables("lime-core-cj-5-41ff4f3dcd-ec759057", "lime-core-cj-(small-6|big5-7|hkscs-8)-.+-lime",
                "cj|Cangjie3-Plus \\(MIT\\).*", "倉頡輸入法"));
        ALL.put(LIME.DB_TABLE_PHONETIC, new SharedTables("lime-core-phonetic-35b041c2a1da9ff2", "lime-core-phonetic-3-.+-lime",
                "phonetic|OpenVanilla bpmf-ext\\.cin.*", "注音輸入法"));
        ALL.put(LIME.DB_TABLE_ARRAY, new SharedTables("lime-core-array-15b9a5edd166434d",
                "v2026-1\\.0-20260329|array30-regular-v2026-1\\.0|ar30reg-v2026-1\\.(0|11)",
                "array|array30-.*|廖明德 \\(行列輸入法\\), gontera.*", "行列30", "行列輸入法"));
    }

    private final String version, olderVersions, olderSources;
    /** The names in the supplied files. Another one is from the user. */
    private final List<String> names;

    private SharedTables(String version, String olderVersions, String olderSources, String... names) {
        this.version = version;
        this.olderVersions = olderVersions;
        this.olderSources = "(?s)(" + olderSources + ")";
        this.names = Arrays.asList(names);
    }

    /**
     * The installed table is an older one of LIME. It is not enough to look at the version: the user can change it, and the oldest files have none.
     *
     * @param version and source: the rows of the table {@code im}, or null
     * @return false also for a table of the user
     */
    public static boolean isOlder(String table, String version, String source) {
        SharedTables shared = ALL.get(table);
        if (shared == null || shared.version.equals(version)) return false;
        return source != null && source.matches(shared.olderSources) || version != null && version.matches(shared.olderVersions);
    }

    static int updateOf(SQLiteDatabase db, String table) {
        if (!ALL.containsKey(table) || !isOlder(table, info(db, table, "version"), info(db, table, LIME.IM_SOURCE))) return NONE;
        if (!LIME.DB_TABLE_PHONETIC.equals(table)) return OLDER;
        // Both tables of 注音連打 have this code of initials, and no other table has it.
        try (Cursor row = db.rawQuery("SELECT 1 FROM phonetic WHERE code='1g' AND word='不是' LIMIT 1", null)) {
            return row.moveToFirst() ? OLDER_WITH_PHRASES : OLDER;
        }
    }

    private static String info(SQLiteDatabase db, String table, String title) {
        try (Cursor row = db.rawQuery("SELECT desc FROM main.im WHERE code=? AND title=? LIMIT 1", new String[]{table, title})) {
            return row.moveToFirst() ? row.getString(0) : null;
        }
    }

    /** What belongs to the user in an installed table, for the time of one import. All of it runs in the transaction of the import. */
    static final class Kept {
        private final String table;
        private final List<Object[]> rows = new ArrayList<>(), settings = new ArrayList<>(), disabled = new ArrayList<>();

        /**
         * Before the old rows go. {@code old_rows} of the file has all pairs of code and word that an older supplied table had and the new one
         * has not. So every other row that the new table does not have is from the user, also without a pick.
         *
         * @return null if the attached file {@code sourceDB} has no such list. Then nothing is kept.
         */
        static Kept of(SQLiteDatabase db, String table, String source, boolean withScores) {
            if (!ALL.containsKey(table) || LimeDatabaseFile.columns(db, "sourceDB", "old_rows").isEmpty()) return null;
            Kept kept = new Kept(table);
            read(db, kept.rows, "SELECT code,word," + (withScores ? "ifnull(score,0)" : "0") + " FROM main." + table + " AS i WHERE code<>'' AND word<>''"
                    + " AND NOT EXISTS (SELECT 1 FROM sourceDB." + source + " AS n WHERE n.code=lower(i.code) AND n.word=i.word)"
                    + " AND NOT EXISTS (SELECT 1 FROM sourceDB.old_rows AS o WHERE o.code=lower(i.code) AND o.word=i.word) ORDER BY _id");
            List<String> names = new ArrayList<>(ALL.get(table).names);
            names.add(""); // LIME shows its own name then.
            for (int i = 0; i < LIME.IM_CODES.length; i++) if (table.equals(LIME.IM_CODES[i])) names.add(LIME.IM_FULL_NAMES[i]);
            List<String> arguments = new ArrayList<>(Arrays.asList(table, LIME.DB_KEYBOARD, LIME.IM_LIME_ENDKEY, LIME.IM_FULL_NAME));
            arguments.addAll(names);
            // The iPhone has the switch 停用 in a row "disable", and a backup can bring it here.
            read(db, kept.settings, "SELECT title,desc,keyboard FROM main.im WHERE code=? AND (title IN (?,?,'disable') OR title=? AND ifnull(desc,'') NOT IN ("
                    + String.join(",", Collections.nCopies(names.size(), "?")) + "))", arguments.toArray(new String[0]));
            read(db, kept.disabled, "SELECT title,disable FROM main.im WHERE code=? AND disable IS NOT NULL", table);
            return kept;
        }

        private Kept(String table) {
            this.table = table;
        }

        private static void read(SQLiteDatabase db, List<Object[]> list, String query, String... arguments) {
            try (Cursor cursor = db.rawQuery(query, arguments)) {
                while (cursor.moveToNext()) {
                    Object[] row = new Object[cursor.getColumnCount()];
                    for (int i = 0; i < row.length; i++) row[i] = cursor.getString(i);
                    list.add(row);
                }
            }
        }

        /** After the new rows and the learned words. A picked row of the user is there already. */
        void putRowsBack(SQLiteDatabase db) {
            boolean phonetic = LIME.DB_TABLE_PHONETIC.equals(table);
            for (Object[] row : rows) {
                String code = (String) row[0], toneless = phonetic ? code.replaceAll("[ 3467]", "") : null;
                db.execSQL("INSERT INTO main." + table + "(code,code3r,word,score) SELECT ?,?,?,CAST(? AS INTEGER) WHERE NOT EXISTS (SELECT 1 FROM main."
                        + table + " WHERE code=? AND word=?)", new Object[]{code, toneless, row[1], row[2], code, row[1]});
            }
        }

        /** After the rows of {@code im} of the file: the keyboard, the end key and the name of the user, and if the table is switched off. */
        void putSettingsBack(SQLiteDatabase db) {
            for (Object[] row : settings) {
                db.execSQL("DELETE FROM main.im WHERE code=? AND title=?", new Object[]{table, row[0]});
                db.execSQL("INSERT INTO main.im(code,title,desc,keyboard) VALUES(?,?,?,?)", new Object[]{table, row[0], row[1], row[2]});
            }
            for (Object[] row : disabled) db.execSQL("UPDATE main.im SET disable=? WHERE code=? AND title=?", new Object[]{row[1], table, row[0]});
        }
    }
}

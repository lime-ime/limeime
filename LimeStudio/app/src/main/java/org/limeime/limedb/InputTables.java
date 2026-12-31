package org.limeime.limedb;

import android.database.Cursor;

import org.sqlite.database.sqlite.SQLiteDatabase;

import java.util.Arrays;
import java.util.List;

/**
 * The tables that go with 行列 and 注音: 簡碼, 特別碼, the phrases of 行列, and the symbols of 注音 (issue 443). The files of LIME 7 have them,
 * with their information in {@code extra_im}. The statements are those of {@code desktop.sql} of lime-core.
 */
final class InputTables {
    private InputTables() { }

    private static List<String> of(String table) {
        switch (table) {
            case "array": return Arrays.asList("array_shortcode", "array_special", "array_phrase");
            case "phonetic": return Arrays.asList("phonetic_symbol");
            default: return Arrays.asList();
        }
    }

    /**
     * Copies the tables of the attached file {@code sourceDB} that go with {@code table}. A table with rows that LIME did not supply is from
     * the user and stays. Call it in the transaction of the import.
     */
    static void copy(SQLiteDatabase db, String table) {
        if (LimeDatabaseFile.columns(db, "sourceDB", "extra_im").isEmpty()) return;
        for (String extra : of(table)) {
            if (LimeDatabaseFile.columns(db, "sourceDB", extra).isEmpty() || isOfUser(db, extra)) continue;
            // An empty table of an old version has no column position.
            if (!LimeDatabaseFile.columns(db, "main", extra).isEmpty() && !LimeDatabaseFile.columns(db, "main", extra).contains("position")) {
                db.execSQL("DROP TABLE main." + extra);
            }
            db.execSQL("CREATE TABLE IF NOT EXISTS main." + extra + "(_id INTEGER PRIMARY KEY AUTOINCREMENT, code text, position integer, word text)");
            db.execSQL("DELETE FROM main." + extra);
            db.execSQL("INSERT INTO main." + extra + "(code,position,word) SELECT code,position,word FROM sourceDB." + extra + " ORDER BY _id");
            db.execSQL("CREATE UNIQUE INDEX IF NOT EXISTS main." + extra + "_idx_code ON " + extra + "(code,position)");
            db.execSQL("CREATE INDEX IF NOT EXISTS main." + extra + "_idx_word ON " + extra + "(word)");
            db.execSQL("DELETE FROM main.im WHERE code=?", new Object[]{extra});
            db.execSQL("INSERT INTO main.im(code,title,desc) SELECT code,title,desc FROM sourceDB.extra_im WHERE code=?", new Object[]{extra});
        }
    }

    private static boolean isOfUser(SQLiteDatabase db, String table) {
        if (LimeDatabaseFile.columns(db, "main", table).isEmpty()) return false;
        String version = "lime-core-" + (table.equals("phonetic_symbol") ? "phonetic-symbol-" : "array-") + "*";
        try (Cursor row = db.rawQuery("SELECT 1 FROM main." + table + " WHERE NOT EXISTS (SELECT 1 FROM main.im WHERE code=? AND title='version'"
                + " AND desc GLOB ? AND desc NOT GLOB '*-lime') LIMIT 1", new String[]{table, version})) {
            return row.moveToFirst();
        }
    }
}

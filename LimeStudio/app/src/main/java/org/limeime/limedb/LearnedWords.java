package org.limeime.limedb;

import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import android.database.sqlite.SQLiteStatement;

import org.limeime.global.LIME;

import java.util.Set;

/**
 * The words that the user learned in a mapping table (score &gt; 0), saved in {@code <table>_user} while
 * the table is replaced or removed.
 *
 * <p>All methods must run in a transaction, and they throw if anything fails. A saved copy only goes away
 * after its words are back in the table.
 */
final class LearnedWords {
    private static final String LEARNED = LIME.DB_COLUMN_WORD + " is not null and " + LIME.DB_COLUMN_SCORE + " > 0";

    private LearnedWords() {
    }

    /** Saves the learned words. Words of an older copy that was not put back stay; the higher score wins. */
    static void save(SQLiteDatabase db, String table) {
        String copy = table + "_user";
        Set<String> columns = LimeDatabaseFile.columns(db, copy);
        if (columns.isEmpty()) {
            if (hasRows(db, table, LEARNED)) {
                db.execSQL("create table " + copy + " as select * from " + table + " where " + LEARNED
                        + " order by " + LIME.DB_COLUMN_SCORE + " desc");
            }
            return;
        }
        if (!hasRows(db, table, LEARNED)) return;

        columns.retainAll(LimeDatabaseFile.columns(db, table));
        columns.remove(LIME.DB_COLUMN_SCORE);
        StringBuilder names = new StringBuilder();
        for (String column : columns) names.append(column).append(", ");
        // With max(), SQLite takes the other columns from the row with the highest score.
        db.execSQL("create table " + copy + "_new as select " + names + "max(score) as score from ("
                + "select " + names + "score from " + copy
                + " union all select " + names + "score from " + table + " where " + LEARNED
                + ") group by code, word order by max(score) desc");
        db.execSQL("drop table " + copy);
        db.execSQL("alter table " + copy + "_new rename to " + copy);
    }

    /**
     * Puts the saved words back with their scores and then deletes the copy.
     *
     * @return the number of words
     */
    static int putBack(SQLiteDatabase db, String table) {
        String copy = table + "_user";
        if (LimeDatabaseFile.columns(db, copy).isEmpty()) return 0;
        boolean phonetic = LIME.DB_TABLE_PHONETIC.equals(table);
        int count = 0;
        try (Cursor words = db.rawQuery("select code, word, max(score) from " + copy
                + " where code <> '' and word <> '' group by code, word", null);
             SQLiteStatement update = db.compileStatement("update " + table + " set score=? where code=? and word=?");
             SQLiteStatement insert = db.compileStatement("insert into " + table + " (score, code, word"
                     + (phonetic ? ", code3r) values (?, ?, ?, ?)" : ") values (?, ?, ?)"))) {
            while (words.moveToNext()) {
                String code = words.getString(0);
                bind(update, words.getInt(2), code, words.getString(1));
                if (update.executeUpdateDelete() == 0) {
                    bind(insert, words.getInt(2), code, words.getString(1));
                    if (phonetic) insert.bindString(4, code.replaceAll("[ 3467]", ""));
                    insert.executeInsert();
                }
                count++;
            }
        }
        db.execSQL("drop table " + copy);
        return count;
    }

    private static void bind(SQLiteStatement statement, int score, String code, String word) {
        statement.bindLong(1, score);
        statement.bindString(2, code);
        statement.bindString(3, word);
    }

    private static boolean hasRows(SQLiteDatabase db, String table, String where) {
        try (Cursor cursor = db.rawQuery("select 1 from " + table + " where " + where + " limit 1", null)) {
            return cursor.moveToFirst();
        }
    }
}

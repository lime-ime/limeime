package org.limeime.limedb;

import android.database.Cursor;
import android.util.Log;
import org.sqlite.database.sqlite.SQLiteDatabase;
import org.sqlite.database.sqlite.SQLiteStatement;

import androidx.annotation.Nullable;

import org.limeime.global.LIME;

import org.limeime.core.LimeLd;
import org.limeime.core.LimeLearn;

import java.io.File;
import java.util.ArrayList;
import java.util.List;
import java.util.Set;

/**
 * The words that the user learned in a mapping table (with a score or a pick), saved in {@code <table>_user} while
 * the table is replaced or removed.
 *
 * <p>All methods must run in a transaction, and they throw if anything fails. A saved copy only goes away
 * after its words are back in the table.
 */
final class LearnedWords {
    /** lime-core has the picks of a word in the rows with the context {@code @#table/code}. LIME only reads them. */
    private static final String PLACE = "'@#%s/'||%<s." + LIME.DB_COLUMN_CODE + " AND n.word=%<s." + LIME.DB_COLUMN_WORD;

    private LearnedWords() {
    }

    /**
     * How often the user picked a row of an input table, as SQL for a query of this table without another name. lime-core has this number.
     * Until the first start is complete, also after an import, the score of the row can be larger.
     */
    static String uses(SQLiteDatabase db, String table) {
        return isInputTable(table) && FirstStart.canSearch(db) ? count(table) : usesToKeep(db, table);
    }

    /** For a copy of the rows, from which another first start takes the numbers. A new word of the user has only a score. */
    static String usesToKeep(SQLiteDatabase db, String table) {
        String score = "ifnull(" + table + "." + LIME.DB_COLUMN_SCORE + ",0)";
        if (!isInputTable(table) || LimeDatabaseFile.columns(db, "ngram").isEmpty()) return score;
        return "max(" + score + "," + count(table) + ")";
    }

    private static String count(String table) {
        return "ifnull((SELECT n.userscore FROM main.ngram AS n WHERE n.context=" + String.format(PLACE, table) + "),0)";
    }

    private static boolean isInputTable(String table) {
        return !table.equals(LIME.DB_TABLE_RELATED) && !table.equals(LIME.DB_TABLE_IM) && !table.equals(LIME.DB_TABLE_KEYBOARD)
                && !table.endsWith("_user");
    }

    /**
     * A pick before the first start is complete. The first start brings it to lime-core.
     *
     * @param code  of the row, or null for each row of the word
     * @param least the new score is larger
     * @return false: nothing changed, because lime-core keeps the picks now
     */
    static boolean raiseScore(SQLiteDatabase db, String table, @Nullable String code, String word, int least) {
        db.beginTransactionNonExclusive(); // The first start cannot end between the question and the change.
        try {
            if (FirstStart.canSearch(db)) return false;
            Object[] row = code == null ? new Object[]{least, word} : new Object[]{least, word, code};
            db.execSQL("UPDATE " + table + " SET " + LIME.DB_COLUMN_SCORE + "=max(" + usesToKeep(db, table) + ",?)+1 WHERE " + LIME.DB_COLUMN_WORD
                    + "=?" + (code == null ? "" : " AND " + LIME.DB_COLUMN_CODE + "=?"), row);
            db.setTransactionSuccessful();
            return true;
        } finally {
            db.endTransaction();
        }
    }

    /** The same for each row of the word, with the number of the picked row, as {@code lime_learn_word} counts. */
    static boolean raiseWord(SQLiteDatabase db, String table, String code, String word) {
        db.beginTransactionNonExclusive();
        try {
            int least = 0;
            try (Cursor row = db.rawQuery("SELECT max(" + usesToKeep(db, table) + ") FROM " + table + " WHERE " + LIME.DB_COLUMN_WORD + "=? AND "
                    + LIME.DB_COLUMN_CODE + "=?", new String[]{word, code})) {
                if (row.moveToFirst()) least = row.getInt(0);
            }
            boolean raised = raiseScore(db, table, null, word, least);
            db.setTransactionSuccessful();
            return raised;
        } finally {
            db.endTransaction();
        }
    }

    /** A key of {@code lime_core}: the learned rows of this table still wait for {@code lime_learning_forget_table}. */
    private static final String WAITS = "lime_forget/";

    /**
     * The user removes a table with its learned words. In the transaction that empties the table. lime-core needs its own transaction, so
     * {@link #forgetWaiting} comes after the commit. A stop or an error before that leaves this mark, and the next start tries again.
     */
    static void forgetLater(SQLiteDatabase db, String table) {
        if (!isInputTable(table)) return;
        db.execSQL("DROP TABLE IF EXISTS " + table + "_user");
        db.execSQL("CREATE TABLE IF NOT EXISTS lime_core(key TEXT PRIMARY KEY, value TEXT)");
        db.execSQL("INSERT OR REPLACE INTO lime_core(key,value) VALUES(?,'1')", new Object[]{WAITS + table});
    }

    /** Not inside a transaction. An error is in the log, and the table keeps its mark. */
    static void forgetWaiting(SQLiteDatabase db, File database) {
        List<String> tables = new ArrayList<>();
        if (LimeDatabaseFile.columns(db, "lime_core").isEmpty()) return;
        try (Cursor rows = db.rawQuery("SELECT substr(key,?) FROM lime_core WHERE key>=? AND key<?",
                new String[]{String.valueOf(WAITS.length() + 1), WAITS, "lime_forget0"})) {
            while (rows.moveToNext()) tables.add(rows.getString(0));
        }
        for (String table : tables) {
            try {
                LimeLearn.forgetTable(database, table);
                db.execSQL("DELETE FROM lime_core WHERE key=?", new Object[]{WAITS + table});
            } catch (LimeLd.Failure e) {
                Log.e("LearnedWords", "The learned rows of " + table + " stay until the next try", e);
            }
        }
    }

    static boolean waits(SQLiteDatabase db, String table) {
        return !LimeDatabaseFile.columns(db, "lime_core").isEmpty() && hasRows(db, "lime_core", "key='" + WAITS + table + "'");
    }

    /**
     * For an import that replaces a table in one transaction: the old learning goes in the same transaction, or stays. The statements are
     * the ones above {@code lime_learning_forget_table} in lime_learn.h. After the commit, the caller calls {@code lime_data_changed}.
     */
    static void forget(SQLiteDatabase db, String table) {
        if (!isInputTable(table)) return;
        db.execSQL("DROP TABLE IF EXISTS " + table + "_user");
        if (!LimeDatabaseFile.columns(db, "lime_core").isEmpty()) db.execSQL("DELETE FROM lime_core WHERE key=?", new Object[]{WAITS + table});
        if (LimeDatabaseFile.columns(db, "ngram").isEmpty()) return;
        String rows = String.format("context>='@#%1$s/' AND context<'@#%1$s0' AND instr(context,' #%1$s/')=0", table);
        db.execSQL("CREATE TABLE IF NOT EXISTS lime_core(key TEXT PRIMARY KEY, value TEXT)");
        db.execSQL("DELETE FROM ngram WHERE " + rows + " AND customorder IS NULL");
        db.execSQL("UPDATE ngram SET userscore=0 WHERE " + rows);
        db.execSQL(String.format("DELETE FROM lime_core WHERE key='lime_forgotten_scores/%1$s' OR key>='lime_place/@#%1$s/'"
                + " AND key<'lime_place/@#%1$s0'", table));
        db.execSQL(String.format("INSERT OR REPLACE INTO lime_core(key,value) VALUES('lime_forgotten/%1$s',"
                + "max(coalesce((SELECT CAST(value AS INTEGER)+1 FROM lime_core WHERE key='lime_forgotten/%1$s'),1),"
                + "CAST(strftime('%%s','now') AS INTEGER)-1577836800))", table));
    }

    /** Saves the learned words. Words of an older copy that was not put back stay; the higher score wins. */
    static void save(SQLiteDatabase db, String table) {
        String copy = table + "_user", uses = usesToKeep(db, table);
        String learned = LIME.DB_COLUMN_WORD + " is not null and " + uses + ">0";
        if (!hasRows(db, table, learned)) return;
        Set<String> columns = LimeDatabaseFile.columns(db, table), old = LimeDatabaseFile.columns(db, copy);
        columns.remove(LIME.DB_COLUMN_SCORE);
        if (!old.isEmpty()) columns.retainAll(old);
        StringBuilder names = new StringBuilder();
        for (String column : columns) names.append(column).append(", ");
        String words = "select " + names + uses + " as score from " + table + " where " + learned;
        if (old.isEmpty()) {
            db.execSQL("create table " + copy + " as " + words + " order by score desc");
            return;
        }
        // With max(), SQLite takes the other columns from the row with the highest score.
        db.execSQL("create table " + copy + "_new as select " + names + "max(score) as score from (select " + names + "score from " + copy
                + " union all " + words + ") group by code, word order by max(score) desc");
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

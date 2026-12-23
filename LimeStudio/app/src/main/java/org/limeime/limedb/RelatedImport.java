package org.limeime.limedb;

import android.content.Context;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import android.database.sqlite.SQLiteStatement;

import org.limeime.R;
import org.limeime.global.LIME;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.zip.GZIPInputStream;

/**
 * Imports related words from the attached database {@code sourceDB} and keeps what the user learned or added.
 * It must run in a transaction.
 *
 * <p>In the table, {@code score} counts how often the user picked the pair, and {@code basescore} is the
 * supplied number.
 */
final class RelatedImport {
    /** A pair of the present table. */
    private static final class Pair {
        final String first;
        final String second;
        int learned;
        /** Usually one. A few released pairs are in the table two times. */
        final List<Integer> numbers = new ArrayList<>(1);
        /** Those of the numbers that LIME did not supply. */
        final List<Integer> ownNumbers = new ArrayList<>(1);

        Pair(String first, String second) {
            this.first = first;
            this.second = second;
        }
    }

    private static final class Row {
        final String first;
        final String second;
        int learned;
        int number;

        Row(String first, String second, int learned, int number) {
            this.first = first;
            this.second = second;
            this.learned = learned;
            this.number = number;
        }
    }

    private interface Supplied {
        void add(String first, String second, int number);
    }

    private final SQLiteDatabase db;
    private final Context context;
    private final Map<String, Pair> present = new LinkedHashMap<>();

    private RelatedImport(SQLiteDatabase db, Context context) {
        this.db = db;
        this.context = context;
    }

    /**
     * @param keepUnused true keeps every present pair. False removes the pairs that LIME supplied and the
     *                   user never picked, so that the file takes their place.
     */
    static void run(SQLiteDatabase db, Context context, boolean keepUnused) throws IOException {
        new RelatedImport(db, context).run(keepUnused);
    }

    private void run(boolean keepUnused) throws IOException {
        readPresent();
        if (!keepUnused) removeUnused();
        List<Row> rows = readFile();

        for (Row row : rows) {
            Pair pair = present.get(key(row.first, row.second));
            if (pair != null) row.learned = Math.max(row.learned, pair.learned);
        }
        // Later, so that a pair that is in the file two times gets the learned score in both rows.
        for (Row row : rows) present.remove(key(row.first, row.second));
        for (Pair pair : present.values()) {
            for (int number : pair.numbers) rows.add(new Row(pair.first, pair.second, pair.learned, number));
        }
        write(rows);
    }

    private void readPresent() {
        try (Cursor cursor = db.rawQuery("SELECT pword, cword, score, basescore FROM related ORDER BY _id", null)) {
            while (cursor.moveToNext()) {
                String key = key(cursor.getString(0), cursor.getString(1));
                Pair pair = present.get(key);
                if (pair == null) {
                    pair = new Pair(cursor.getString(0), cursor.getString(1));
                    present.put(key, pair);
                }
                pair.learned = Math.max(pair.learned, cursor.getInt(2));
                pair.numbers.add(cursor.getInt(3));
                pair.ownNumbers.add(cursor.getInt(3));
            }
        }
    }

    private void removeUnused() throws IOException {
        readReleased(this::markSupplied);
        // Only after the first list, because this one needs a copy of the whole default database.
        if (hasUnusedPairOfTheUser()) readDefault(this::markSupplied);
        present.values().removeIf(pair -> pair.learned <= 0
                && (pair.ownNumbers.isEmpty() || pair.second == null || pair.second.isEmpty()));
    }

    private boolean hasUnusedPairOfTheUser() {
        for (Pair pair : present.values()) {
            if (pair.learned <= 0 && !pair.ownNumbers.isEmpty()) return true;
        }
        return false;
    }

    private void markSupplied(String first, String second, int number) {
        Pair pair = present.get(key(first, second));
        if (pair != null) pair.ownNumbers.removeAll(Collections.singleton(number));
    }

    private List<Row> readFile() {
        String[] scores = LimeDatabaseFile.relatedScores(
                LimeDatabaseFile.columns(db, "sourceDB", LIME.DB_TABLE_RELATED));
        List<Row> rows = new ArrayList<>();
        try (Cursor cursor = db.rawQuery("SELECT pword, cword, " + scores[0] + ", " + scores[1]
                + " FROM sourceDB.related WHERE pword IS NOT NULL ORDER BY rowid", null)) {
            while (cursor.moveToNext()) {
                rows.add(new Row(cursor.getString(0), cursor.getString(1), cursor.getInt(2), cursor.getInt(3)));
            }
        }
        return rows;
    }

    private void write(List<Row> rows) {
        db.delete(LIME.DB_TABLE_RELATED, null, null);
        try (SQLiteStatement insert = db.compileStatement(
                "INSERT INTO related (pword, cword, score, basescore) VALUES (?, ?, ?, ?)")) {
            for (Row row : rows) {
                insert.clearBindings();
                if (row.first != null) insert.bindString(1, row.first);
                if (row.second != null) insert.bindString(2, row.second);
                insert.bindLong(3, row.learned);
                insert.bindLong(4, row.number);
                insert.executeInsert();
            }
        }
    }

    /** All pairs of the table that LIME released since 2015, with their numbers. */
    private void readReleased(Supplied supplied) throws IOException {
        try (BufferedReader reader = new BufferedReader(new InputStreamReader(new GZIPInputStream(
                context.getResources().openRawResource(R.raw.related_released)), StandardCharsets.UTF_8))) {
            String line;
            while ((line = reader.readLine()) != null) {
                String[] parts = line.split("\t");
                supplied.add(parts[0], parts[1], Integer.parseInt(parts[2]));
            }
        }
    }

    /** All pairs of the table that comes with this LIME. */
    private void readDefault(Supplied supplied) throws IOException {
        File copy = File.createTempFile("default", ".db", context.getCacheDir());
        try {
            try (InputStream input = context.getResources().openRawResource(R.raw.lime);
                 OutputStream output = new FileOutputStream(copy)) {
                LimeDatabaseFile.copy(input, output);
            }
            try (SQLiteDatabase source = LimeDatabaseFile.open(copy);
                 Cursor cursor = source.rawQuery("SELECT pword, cword, basescore FROM related", null)) {
                while (cursor.moveToNext()) {
                    supplied.add(cursor.getString(0), cursor.getString(1), cursor.getInt(2));
                }
            }
        } finally {
            LimeDatabaseFile.delete(copy);
        }
    }

    private static String key(String first, String second) {
        return first + '\t' + second;
    }
}

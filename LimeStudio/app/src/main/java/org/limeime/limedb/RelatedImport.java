package org.limeime.limedb;

import android.content.Context;
import android.database.Cursor;
import org.sqlite.database.sqlite.SQLiteDatabase;
import org.sqlite.database.sqlite.SQLiteStatement;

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
import java.util.HashMap;
import java.util.HashSet;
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
        /** The numbers that LIME released for the pair. Only filled if they matter. */
        final List<Integer> released = new ArrayList<>(0);

        Pair(String first, String second) {
            this.first = first;
            this.second = second;
        }

        /** The number of the user, or 0. The default table has a row without a second word: no edit. */
        int edited() {
            return ownNumbers.isEmpty() || isIncomplete() ? 0 : Math.max(Collections.max(ownNumbers), 0);
        }

        /** LIME supplied it, and the user never picked it. */
        boolean isUnused() {
            return learned <= 0 && (ownNumbers.isEmpty() || isIncomplete());
        }

        boolean isIncomplete() {
            return second == null || second.isEmpty();
        }

        /** LIME gives 0 to a pair that it learned. For a pair with a released number, 0 is from the user. */
        boolean isSetToZero() {
            return !ownNumbers.isEmpty() && edited() == 0 && !released.isEmpty();
        }
    }

    static final class Row {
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
     * @param keepUnused true keeps every present pair, and a pair whose number the user changed keeps its
     *                   place. False removes the pairs that LIME supplied and the
     *                   user never picked, so that the file takes their place.
     */
    static void run(SQLiteDatabase db, Context context, boolean keepUnused) throws IOException {
        new RelatedImport(db, context).run(keepUnused);
    }

    /**
     * The rows that {@link RelatedUpdate} gives to the table, with the new supplied table {@code source}. The pairs
     * that LIME supplied and the user never picked are gone, and a pair whose number the user changed keeps its place.
     * This only reads, and it needs no transaction.
     */
    static List<Row> updated(SQLiteDatabase db, SQLiteDatabase source, Context context) throws IOException {
        RelatedImport update = new RelatedImport(db, context);
        update.readPresent();
        List<Row> rows = update.keepNumbersOfTheUser(readFile(source, "main"), true);
        update.present.values().removeIf(Pair::isUnused);
        update.addPresent(rows);
        return rows;
    }

    private void run(boolean keepUnused) throws IOException {
        readPresent();
        if (!keepUnused) removeUnused();
        List<Row> rows = readFile(db, "sourceDB");

        if (keepUnused) rows = keepNumbersOfTheUser(rows, false);
        addPresent(rows);
        write(rows);
    }

    /** Adds the learned scores, and the present pairs that the new table does not have. */
    private void addPresent(List<Row> rows) {
        for (Row row : rows) {
            Pair pair = present.get(key(row.first, row.second));
            if (pair != null) row.learned = Math.max(row.learned, pair.learned);
        }
        // Later, so that a pair that is in the file two times gets the learned score in both rows.
        for (Row row : rows) present.remove(key(row.first, row.second));
        for (Pair pair : present.values()) {
            for (int number : pair.numbers) rows.add(new Row(pair.first, pair.second, pair.learned, number));
        }
    }

    /** All present pairs with one first word, and all new ones. */
    private static final class Group {
        final List<Pair> edited = new ArrayList<>(1);
        final List<Integer> old = new ArrayList<>();
        final List<Integer> table = new ArrayList<>();
        final List<Integer> others = new ArrayList<>();
        boolean changes;
    }

    /**
     * Gives each pair whose number the user changed a new number, so that it keeps its place among the pairs
     * with the same first word. These pairs are then in the result once, and no longer in {@link #present}.
     *
     * @param dropUnused the unused supplied pairs go, so only their old places count
     */
    private List<Row> keepNumbersOfTheUser(List<Row> rows, boolean dropUnused) throws IOException {
        Map<String, List<Integer>> newNumbers = new HashMap<>();
        for (Row row : rows) {
            String key = key(row.first, row.second);
            List<Integer> numbers = newNumbers.get(key);
            if (numbers == null) newNumbers.put(key, numbers = new ArrayList<>(1));
            numbers.add(row.number);
            markSupplied(row.first, row.second, row.number);
        }
        readReleased((first, second, number) -> {
            Pair pair = present.get(key(first, second));
            if (pair == null || pair.ownNumbers.isEmpty()) return;
            // The list also has the numbers of the new table. They do not show what the user saw before.
            List<Integer> numbers = newNumbers.get(key(first, second));
            boolean isNew = numbers != null && numbers.contains(number);
            if (!isNew && (pair.numbers.size() > 1 || pair.numbers.get(0) != number)) pair.released.add(number);
            markSupplied(first, second, number);
        });

        Map<String, Group> groups = new HashMap<>();
        for (Pair pair : present.values()) {
            if (pair.edited() == 0) continue;
            Group group = groups.get(pair.first);
            if (group == null) groups.put(pair.first, group = new Group());
            group.edited.add(pair);
        }
        for (Map.Entry<String, Pair> entry : present.entrySet()) {
            Pair pair = entry.getValue();
            Group group = groups.get(pair.first);
            if (group == null) continue;
            group.old.addAll(pair.edited() > 0 ? Collections.singletonList(pair.edited()) : pair.numbers);
            if (pair.edited() == 0 && !newNumbers.containsKey(entry.getKey()) && !(dropUnused && pair.isUnused())) {
                group.others.addAll(pair.numbers);
            }
        }

        List<Row> result = new ArrayList<>(rows.size());
        for (Row row : rows) {
            String key = key(row.first, row.second);
            Pair pair = present.get(key);
            if (pair != null && (pair.edited() > 0 || pair.isSetToZero())) continue;
            result.add(row);
            Group group = groups.get(row.first);
            if (group == null) continue;
            group.table.add(row.number);
            // If no other pair changes, the number of the user already has the scale of this table.
            if (pair == null || !new HashSet<>(pair.numbers).equals(new HashSet<>(newNumbers.get(key)))) {
                group.changes = true;
            }
        }

        for (Group group : groups.values()) {
            List<RelatedPlaces.Edit> edits = new ArrayList<>();
            for (Pair pair : group.edited) {
                List<Integer> numbers = newNumbers.get(key(pair.first, pair.second));
                edits.add(new RelatedPlaces.Edit(pair.edited(), pair.released,
                        numbers == null ? null : Collections.min(numbers)));
                if (numbers != null) edits.get(edits.size() - 1).supplied.addAll(numbers);
            }
            if (group.changes) RelatedPlaces.place(edits, group.old, group.table, group.others);
            for (int i = 0; i < edits.size(); i++) {
                Pair pair = group.edited.get(i);
                int number = group.changes ? edits.get(i).number() : pair.edited();
                result.add(new Row(pair.first, pair.second, pair.learned, number));
            }
        }
        // The pairs that the user set to 0 stay in the present table, like all pairs that the file does not have.
        for (Group group : groups.values()) {
            for (Pair pair : group.edited) present.remove(key(pair.first, pair.second));
        }
        return result;
    }

    /** In parts, so that the keyboard can read in between. */
    private void readPresent() {
        long last = Long.MIN_VALUE;
        while (true) {
            long before = last;
            try (Cursor cursor = db.rawQuery("SELECT pword, cword, score, basescore, _id FROM related WHERE _id > "
                    + last + " ORDER BY _id LIMIT 2000", null)) {
                last = readPairs(cursor, last);
            }
            if (last == before) return;
        }
    }

    private long readPairs(Cursor cursor, long last) {
        while (cursor.moveToNext()) {
            last = cursor.getLong(4);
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
        return last;
    }

    private void removeUnused() throws IOException {
        readReleased(this::markSupplied);
        // Only after the first list, because this one needs a copy of the whole default database.
        if (hasUnusedPairOfTheUser()) readDefault(this::markSupplied);
        present.values().removeIf(Pair::isUnused);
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

    private static List<Row> readFile(SQLiteDatabase source, String schema) {
        String[] scores = LimeDatabaseFile.relatedScores(
                LimeDatabaseFile.columns(source, schema, LIME.DB_TABLE_RELATED));
        List<Row> rows = new ArrayList<>();
        try (Cursor cursor = source.rawQuery("SELECT pword, cword, " + scores[0] + ", " + scores[1]
                + " FROM " + schema + ".related WHERE pword IS NOT NULL ORDER BY rowid", null)) {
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

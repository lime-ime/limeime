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

import org.sqlite.database.sqlite.SQLiteDatabase;
import android.os.CancellationSignal;
import android.util.Log;

import androidx.annotation.Nullable;
import androidx.annotation.VisibleForTesting;
import androidx.annotation.WorkerThread;

import org.limeime.core.LimeCore;
import org.limeime.core.LimeLd;
import org.limeime.core.LimeLearn;
import org.limeime.core.LimeNext;

import java.io.File;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.BiFunction;

/**
 * The search of LIME 7 for each input method: one session of lime-core, which reads the input table of {@code lime.db} itself.
 * Each result can be null, and then LIME uses the present search. LdSearch.swift is the same for iOS. See LIME7.md.
 * <p>
 * It also brings the phrases of all tables into {@code ngram}. The session counts an input if each pick is from its lists. Every other
 * input, for example with 許氏, LIME counts itself, in {@link #commit}. So each input counts one time.
 */
public final class LdSearch {
    /**
     * The switch of 快拼 in this search. It works only if the database has the index for it too: {@link #hasQuick}.
     */
    @VisibleForTesting
    public static volatile boolean quick = true;

    private static final String TAG = "LdSearch";
    /** So many inputs can wait while the database is not available. The oldest one goes first. */

    /** The open database of LIME. */
    public interface Database {
        /** Runs the query, or returns null at once if the database is not available now or stops being so. */
        @Nullable
        <T> T readNow(BiFunction<SQLiteDatabase, CancellationSignal, T> query);
    }

    /** The texts of the inputs with several picks that went into the learning here, until the search server takes them. Only on ENDS. */
    private final List<String> counted = new ArrayList<>();
    private static final ExecutorService ENDS = Executors.newSingleThreadExecutor(work -> new Thread(work, TAG));
    /** The list is there before lime-core returns, so the thread of the list does not wait for the rest. */
    private static final ExecutorService RESULTS = Executors.newSingleThreadExecutor(work -> new Thread(work, TAG + " results"));

    private final Database database;
    /** {@link #close} and {@link #newSearch} must not wait for a search, so they do not use the monitor of this object. */
    private volatile LimeLd session; // It changes only with {@link #input}, so that a new one gets the keys.
    /** The options of the session, or of the last one that was not possible. */
    private volatile Options options;
    /** For the words after a commit, of each table. Only with {@link #nextLock}. */
    private LimeNext next;
    private final Object nextLock = new Object();
    /** The number of the newest key. The keyboard gives it in the order of the keys, and the threads can come in another one. */
    private final AtomicInteger newest = new AtomicInteger();

    /** For the present input, which are the next seven. Nobody waits long for it. */
    private final Object input = new Object();
    private String typed = "";
    private final StringBuilder committed = new StringBuilder();
    private int picks;
    /** A pick is not from the session, so LIME counts the whole input. */
    private boolean isForeign;
    /** No key came after the last pick. */
    private boolean isComplete;
    /** The last pick was the first result of its list. */
    private boolean wasFirst;
    /** The switches of the user that are off, as the last input had them: {@link LimeLearn#KNOWN_ONLY} and the others */
    private volatile int switches;

    /** {@link #lookAgain} is in the queue. */
    private final AtomicBoolean looks = new AtomicBoolean();

    /** What waits for the database. */
    private final List<LimeLearn> batches = new ArrayList<>();
    private final List<Use> uses = new ArrayList<>();
    /** Only one thread writes them. It takes this lock after the one of the database. */
    private final Object writing = new Object();

    /** What a session depends on. Another value needs another session. */
    public static final class Options {
        final String table;
        final int keyboard;
        final boolean build, sort, unfinished, quick = LdSearch.quick;

        /**
         * @param table      a name that {@link LimeDB#isValidTableName} accepts
         * @param keyboard   {@link LimeLd#KEYS_STANDARD} or another one
         * @param build      the setting 智慧組詞
         * @param sort       what the user picks often comes first
         * @param unfinished also the longer codes and the shorter codes, in a table without tones
         */
        public Options(String table, int keyboard, boolean build, boolean sort, boolean unfinished) {
            this.table = table;
            this.keyboard = keyboard;
            this.build = build;
            this.sort = sort;
            this.unfinished = unfinished;
        }

        private List<Object> all() {
            return Arrays.asList(table, keyboard, build, sort, unfinished, quick);
        }

        @Override
        public boolean equals(Object other) {
            return other instanceof Options && all().equals(((Options) other).all());
        }

        @Override
        public int hashCode() {
            return all().hashCode();
        }
    }

    /** A phrase has only {@link #first}. A pair has two texts. A pick of a row has a table and places. */
    private static final class Use {
        final String first;
        @Nullable
        final String second, table;
        /** For a table: each has the code of a row, with its tones, and the word. */
        final List<String[]> places;
        /** For a phrase: the user picked it from a list, and LIME did not join it. For a table: each code of the word counts. */
        final boolean picked;
        final int switches;

        Use(String first, @Nullable String second, boolean picked, int switches) {
            this.first = first;
            this.second = second;
            this.table = null;
            this.places = Collections.emptyList();
            this.picked = picked;
            this.switches = switches;
        }

        Use(String table, List<String[]> places, boolean picked, int switches) {
            this.first = "";
            this.second = null;
            this.table = table;
            this.places = places;
            this.picked = picked;
            this.switches = switches;
        }

        /** One batch is one transaction, so all codes of a pick change together. */
        boolean addTo(LimeLearn batch) {
            if (table != null) {
                boolean hasPlace = false;
                for (String[] place : places) {
                    hasPlace |= picked ? batch.addWord(table, place[0], place[1]) : batch.addPlace(table, place[0], place[1]);
                }
                return hasPlace;
            }
            return second == null ? batch.addPhrase(first, picked) : batch.addPair(first, second);
        }
    }

    public LdSearch(Database database) {
        this.database = database;
    }

    /**
     * @param keys    the same as for {@link #newSearch}
     * @param options the input method and its settings
     * @param turn    from {@link #newSearch}
     * @param most    the most results. A longer list starts with the same results.
     * @return never empty with results: null means that LIME uses the present search, and an empty list that nobody needs this
     * search any more
     */
    @Nullable
    @WorkerThread
    public synchronized List<LimeLd.Found> search(String keys, Options wanted, int turn, int most) {
        if (turn != newest.get()) return Collections.emptyList();
        LimeLd current = open(wanted);
        if (current == null) return null;
        // lime-core searches the keys of the session. Without 智慧組詞, LIME can leave out a space of the typed ones.
        if (!wanted.build) synchronized (input) {
            if (turn == newest.get()) current.type(keys);
        }
        current.limit(most);
        for (boolean again = false; ; again = true) {
            try {
                List<LimeLd.Found> found = results(current);
                if (turn != newest.get()) return Collections.emptyList();
                return found == null || found.isEmpty() ? null : found;
            } catch (LimeLd.Failure e) {
                if (e.code == LimeCore.OUTDATED && turn != newest.get()) return Collections.emptyList();
                if (e.code == LimeCore.OUTDATED && !again) continue;
                // close() cancels too, and then this can still be the newest key.
                if (e.code == LimeCore.CANCELLED && turn != newest.get()) return Collections.emptyList();
                Log.w(TAG, "No results", e);
                if (isDamage(e)) closeSession();
                return null;
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt(); // A newer key stops the thread of the older list.
                return Collections.emptyList();
            }
        }
    }

    /** @return null after a close */
    @Nullable
    private static List<LimeLd.Found> results(LimeLd session) throws LimeLd.Failure, InterruptedException {
        CompletableFuture<List<LimeLd.Found>> list = new CompletableFuture<>();
        RESULTS.execute(() -> {
            try {
                session.results(list::complete);
                list.complete(null); // It has no effect after a list.
            } catch (Throwable e) {
                if (!list.completeExceptionally(e)) Log.w(TAG, "An error after the list", e);
            }
        });
        try {
            return list.get();
        } catch (ExecutionException e) {
            if (e.getCause() instanceof LimeLd.Failure) throw (LimeLd.Failure) e.getCause();
            throw new IllegalStateException(e.getCause());
        }
    }

    private static boolean isDamage(LimeLd.Failure e) {
        return e.code == LimeCore.DAMAGED || e.code == LimeCore.OTHER_SCHEMA;
    }

    private LimeLd newSession(File live, Options wanted) throws LimeLd.Failure {
        return new LimeLd(live, wanted.table, wanted.keyboard, wanted.build, wanted.quick, wanted.sort, wanted.unfinished);
    }

    @Nullable
    private LimeLd open(Options wanted) {
        if (wanted.equals(options)) return session;
        // close() runs only while nobody reads. So it finds each session that this makes, and none is made during its work.
        return database.readNow((db, signal) -> {
            closeSession();
            try {
                LimeLd opened = newSession(new File(db.getPath()), wanted);
                if (opened.quick == LimeLd.QUICK_NO_INDEX) Log.w(TAG, "The database has no index for 快拼, and 連打 works without it");
                synchronized (input) {
                    opened.type(typed);
                    session = opened;
                }
            } catch (LimeLd.Failure e) {
                Log.e(TAG, "The present search stays until the database or a setting changes", e);
            }
            options = wanted;
            return session;
        });
    }

    /**
     * For a new key, in the thread that gets the keys. The searches for older keys stop, also those that start later. It never
     * waits.
     *
     * @param keys all keys that the user typed and did not pick yet
     * @return the number for {@link #search}
     */
    public int newSearch(String keys) {
        int turn;
        LimeLd current;
        synchronized (input) {
            turn = newest.incrementAndGet();
            typed = keys;
            isComplete = false;
            current = session;
            if (current != null) current.type(keys);
        }
        if (current != null) current.cancel();
        return turn;
    }

    /**
     * Puts a pick for typed keys into the application. In the thread that gets the keys, and it waits only for {@code commitText}. After
     * it, {@link #newSearch} has the keys that are left, or {@link #endInput} comes.
     *
     * @param word       the text of the candidate, before a change to other characters
     * @param found      from {@link #search}, or null for a candidate of the present search
     * @param isFirst    the first result of the list
     * @param commitText If it throws, nothing was picked.
     */
    public void commit(String word, @Nullable LimeLd.Found found, boolean isFirst, Runnable commitText) {
        LimeLd current;
        long action;
        synchronized (input) {
            current = session;
            // After one pick of LIME, the session cannot know the whole phrase any more.
            action = current == null || found == null || isForeign ? 0 : current.pick(found);
        }
        boolean done = false;
        try {
            commitText.run();
            done = true;
        } finally {
            if (action != 0) current.confirm(action, done);
            if (done) {
                synchronized (input) {
                    picks++;
                    committed.append(word);
                    isComplete = true;
                    wasFirst = isFirst;
                    if (action == 0 || current != session) { // A new session in between does not know this pick.
                        isForeign = true;
                        if (current != null) current.end();
                    }
                }
            }
        }
    }

    /**
     * After an import or an edit of a table, and not after a change of the scores: lime-core finds those itself. It never waits.
     */
    public void tableChanged() {
        LimeLd current = session;
        if (current != null) current.tableChanged();
        else options = null;
        lookAgain();
    }

    /** After each other write to lime.db. The next key does not wait for the look at the changes then. It never waits. */
    void lookAgain() {
        if (session == null || !looks.compareAndSet(false, true)) return;
        ENDS.execute(this::look);
    }

    private void look() {
        looks.set(false);
        LimeLd current = session;
        if (current != null) current.lookAgain();
    }

    /** The first start is complete. A session from before does not know the index of 快拼, so the next search makes a new one. */
    public void modelChanged() {
        options = null;
        ENDS.execute(this::write);
    }

    /**
     * The input ended, so its searches stop and its memory is free. It never waits: another thread does it. If the search for
     * the next input comes first, the memory stays until the end of that one. The phrases of the input go into {@code ngram}.
     *
     * @param switches those of the user that are off: {@link LimeLearn#KNOWN_ONLY} and the others
     */
    public void endInput(int switches) {
        this.switches = switches;
        LimeLd current;
        String phrase;
        String whole;
        boolean hasPhrase, isOnePick, isOwn;
        synchronized (input) {
            newest.incrementAndGet();
            current = session;
            if (typed.isEmpty() && picks == 0) return;
            // As in lime-core: one pick counts only if it took all keys, and not as the first result, because the user only confirmed the order.
            phrase = isForeign && (picks > 1 || isComplete && !wasFirst) ? committed.toString() : null;
            isOnePick = picks == 1;
            hasPhrase = picks > 0 && !isForeign || picks > 1;
            whole = picks > 1 ? committed.toString() : null;
            isOwn = !isForeign;
            forgetInput();
            if (current != null) current.end();
        }
        if (current != null) current.cancel();
        ENDS.execute(() -> {
            if (current != null) current.freeMemory();
            boolean isCounted = false;
            if (current != null && hasPhrase) {
                LimeLearn batch = current.finish(switches);
                isCounted = batch != null && isOwn;
                keep(batch);
            }
            if (phrase != null) {
                keep(new Use(phrase, (String) null, isOnePick, switches));
                isCounted = true;
            }
            if (isCounted && whole != null) counted.add(whole);
            write();
        });
    }

    /**
     * The inputs with several picks that ended are in the learning already. LIME must not count their texts again.
     *
     * @param taking forget them, at the end of the text field
     */
    @WorkerThread
    List<String> countedInputs(boolean taking) {
        try {
            return ENDS.submit(() -> {
                List<String> inputs = new ArrayList<>(counted);
                if (taking) counted.clear();
                return inputs;
            }).get();
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        } catch (ExecutionException e) {
            Log.e(TAG, "counted inputs", e);
        }
        return new ArrayList<>();
    }

    private void forgetInput() {
        typed = "";
        committed.setLength(0);
        picks = 0;
        isForeign = false;
        isComplete = false;
        wasFirst = false;
    }

    /**
     * Phrases that no session knows. Not for the phrases of one input.
     *
     * @param picked   the user picked each one from a list. False: LIME joined them from separate inputs.
     * @param switches see {@link #endInput}
     */
    public void learn(List<String> phrases, boolean picked, int switches) {
        if (phrases.isEmpty()) return;
        ENDS.execute(() -> {
            for (String phrase : phrases) keep(new Use(phrase, (String) null, picked, switches));
            write();
        });
    }

    private void keep(@Nullable LimeLearn batch) {
        if (batch == null) return;
        synchronized (batches) {
            batches.add(batch);
        }
    }

    private void keep(Use use) {
        synchronized (batches) {
            uses.add(use);
        }
    }

    /** One use of a pair: the user committed {@code second} after {@code first}. If the database is not available now, it waits. */
    @WorkerThread
    void learnPair(String first, String second) {
        keep(new Use(first, second, false, 0));
        write();
    }

    /**
     * One pick of the user, for each code of the word in this table. If the database is not available now, it waits.
     *
     * @param code the one of the picked row, with its tones
     */
    @WorkerThread
    void learnWord(String table, String code, String word, int switches) {
        keep(new Use(table, Collections.singletonList(new String[]{code, word}), true, switches));
        write();
    }

    /**
     * One pick of a phrase that LIME built, for these rows of an input table only. If the database is not available now, it waits.
     *
     * @param places each has the code of a row, with its tones, and the word
     */
    @WorkerThread
    void learnPlaces(String table, List<String[]> places, int switches) {
        keep(new Use(table, places, false, switches));
        write();
    }

    /** Writes the uses that wait, so that a decision of the user comes after them. */
    @WorkerThread
    void finishWriting() {
        try {
            ENDS.submit(this::write).get();
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        } catch (ExecutionException e) {
            Log.w(TAG, "The uses wait", e);
        }
    }

    /** What is not possible now stays for the next input. The file cannot be replaced during it. */
    @WorkerThread
    private void write() {
        synchronized (batches) {
            if (batches.isEmpty() && uses.isEmpty()) return;
        }
        database.readNow((db, signal) -> {
            // A pick and the end of its input come from two threads. Both would write what waits, and the pick would count twice.
            synchronized (writing) {
                writeWaiting(db);
            }
            return null;
        });
        lookAgain();
    }

    private void writeWaiting(SQLiteDatabase db) {
        File live = new File(db.getPath());
        if (!FirstStart.canSearch(db)) {
            // The first start takes learned rows from tables. Phrases and pairs have no table row, so they wait here too.
            List<Use> places = new ArrayList<>();
            List<Use> phrases = new ArrayList<>();
            synchronized (batches) {
                for (Use use : uses) {
                    if (use.table != null) places.add(use);
                    else phrases.add(use);
                }
                uses.clear();
            }
            for (Use use : phrases) keep(use);
            for (Use use : places) {
                List<String[]> rest = new ArrayList<>(use.places);
                rest.removeIf(place -> use.picked ? LearnedWords.raiseWord(db, use.table, place[0], place[1])
                        : LearnedWords.raiseScore(db, use.table, place[0], place[1], 0));
                if (!rest.isEmpty()) keep(new Use(use.table, rest, use.picked, use.switches)); // The first start came first.
            }
            return;
        }
        List<Use> newUses;
        List<LimeLearn> waiting;
        synchronized (batches) {
            newUses = new ArrayList<>(uses);
            waiting = new ArrayList<>(batches);
        }
        try {
            for (Use use : newUses) {
                LimeLearn batch = LimeLearn.open(live, use.switches);
                if (use.addTo(batch)) {
                    keep(batch);
                    waiting.add(batch);
                } else {
                    batch.free();
                }
                synchronized (batches) {
                    uses.remove(use);
                }
            }
        } catch (LimeLd.Failure e) {
            Log.w(TAG, "The phrases wait", e);
        }
        for (LimeLearn batch : waiting) {
            try {
                batch.apply(live);
            } catch (LimeLd.Failure e) {
                if (e.code != LimeCore.OUTDATED) {
                    Log.w(TAG, "The phrases wait", e);
                    break;
                }
            }
            synchronized (batches) {
                batches.remove(batch);
            }
            batch.free();
        }
    }

    /**
     * The words that can follow a text. It needs no session, so each table can use it.
     *
     * @param text   the original text before the cursor. It ends with {@code word}.
     * @param word   the last commit
     * @return null: use the related words of the table
     */
    @Nullable
    @WorkerThread
    public List<LimeNext.Word> nextWords(String text, String word, int limit) {
        return database.readNow((db, signal) -> {
            if (FirstStart.isNeeded(db)) return null;
            // close() runs only while nobody reads, so it finds each handle that this opens.
            synchronized (nextLock) {
                try {
                    if (next == null) next = new LimeNext(new File(db.getPath()));
                    return next.words(text, NextWords.length(word), limit);
                } catch (LimeLd.Failure e) {
                    if (e.code != LimeCore.DATABASE_BUSY) Log.w(TAG, "The related words of the table are used", e);
                    if (isDamage(e)) closeNext();
                    return null;
                }
            }
        });
    }

    private void closeNext() {
        synchronized (nextLock) {
            if (next != null) next.close();
            next = null;
        }
    }

    /** Before lime.db is replaced or copied. {@link Database#readNow} must return null until the end of that. */
    public void close() {
        closeSession();
        closeNext();
    }

    /** Another database takes the place of the old one. What the user typed before does not belong to it. After {@link #close}. */
    public void forgetPhrases() {
        synchronized (input) {
            picks = 0;
            committed.setLength(0);
            isForeign = false;
        }
        synchronized (batches) {
            for (LimeLearn batch : batches) batch.free();
            batches.clear();
            uses.clear();
        }
    }

    @VisibleForTesting
    public boolean hasSession() {
        return session != null;
    }

    /** The lists have 快拼: the switch is on, and lime-core found its index. */
    public boolean hasQuick() {
        LimeLd current = session;
        return current != null && current.quick == LimeLd.QUICK_READY;
    }

    private void closeSession() {
        LimeLd last;
        synchronized (input) {
            last = session;
            session = null;
            options = null;
            // The next session does not know the picks before it.
            if (picks > 0) isForeign = true;
            else if (last != null) last.end();
        }
        if (last == null) return;
        keep(last.finish(switches));
        last.close();
    }
}

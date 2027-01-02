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

package org.limeime.core;

import android.util.Log;

import androidx.annotation.Nullable;
import androidx.annotation.WorkerThread;

import java.io.File;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.function.Consumer;

/**
 * One session of the search of lime-core, for one input table of lime.db. The rules are in native/lime-core/include/lime_ld.h.
 * <p>
 * The session knows the typed keys and the picks of the present input, so lime-core can learn its phrases. {@link #type}, {@link #end},
 * {@link #pick}, {@link #confirm} and {@link #finish} never wait for a search. Call them in the order of the user.
 * <p>
 * lime-core reads the input table, the language model and the learning itself, with its own connection to the one lime.db. LimeLd.swift is
 * the same for iOS.
 */
public final class LimeLd {
    private static final String TAG = "LimeLd";

    /** The keyboards. {@link #KEYS_PLAIN} is one whose keys are the keys of the table, for example a physical one. */
    public static final int KEYS_STANDARD = 0, KEYS_ETEN = 1, KEYS_SYMBOLS = 2, KEYS_PLAIN = 3, KEYS_HSU = 4, KEYS_ETEN26 = 5;
    /** The sources of a {@link Found}, as a sum */
    public static final int TABLE = 1, MODEL = 2, LEARNED = 4, BUILT = 8;
    /** The flags of a {@link Found}, as a sum */
    public static final int USED = 1, OTHER_TONE = 2, UNFINISHED = 4, SHORT_CODE = 8, LOOSE = 16;
    /** The states of {@link #quick}: not wanted, in the lists, and a model without a usable index. */
    public static final int QUICK_OFF = 0, QUICK_READY = 1, QUICK_NO_INDEX = 2;

    static {
        System.loadLibrary("limecore");
    }

    /** One result. A pick takes the first {@code keys} typed keys. */
    public static final class Found {
        public final String text;
        public final int keys, sources, flags;
        /** The number of keys of each character, or empty if lime-core does not know them */
        public final int[] cuts;
        /** The code of the row for an unfinished code of a table without tones, else the picked keys, as keys of the table with their tones */
        public final String code;
        /** For {@link #pick} */
        private final LimeLd session;
        private final long revision;
        private final int place;

        private Found(LimeLd session, long revision, int place, String text, int keys, int sources, int flags, int[] cuts, String code) {
            this.session = session;
            this.revision = revision;
            this.place = place;
            this.text = text;
            this.keys = keys;
            this.sources = sources;
            this.flags = flags;
            this.cuts = cuts;
            this.code = code;
        }

        /** The same result, for a pick that takes another number of the typed keys */
        public Found taking(int typedKeys) {
            return new Found(session, revision, place, text, typedKeys, sources, flags, cuts, code);
        }

        @Override
        public String toString() {
            return text + "/" + keys + "/" + sources + "/" + flags;
        }
    }

    /** {@code code} is one of the codes of {@link LimeCore}. */
    public static final class Failure extends IOException {
        public final int code, sqlite;

        Failure(long codes) {
            super("lime-core search: " + (int) (codes >>> 32) + " (" + (int) codes + ")");
            code = (int) (codes >>> 32);
            sqlite = (int) codes;
        }
    }

    /** The state of 快拼, the same for the whole session. With {@link #QUICK_NO_INDEX}, 連打 works as without 快拼. */
    public final int quick;
    /** For all that can last. {@link #lock} is only for the handle, so nobody waits for a search there. */
    private final Object work = new Object(), lock = new Object();
    private long handle;
    /** All of this only with {@link #lock}: the keys that lime-core has */
    private String typed = "";
    /** lime-core refused a key, so it has other keys than the user typed. */
    private boolean isWrong;
    /** A pick waits for {@link #confirm}, or the memory of the last input goes away. Then lime-core takes no key, and it waits here. */
    private boolean isHeld;
    /** The number of keys of the pick that waits */
    private int picked;
    private String later;
    private boolean endsFirst;

    /**
     * @param database the live lime.db
     * @param table    the name of an input table that lime-core knows. It can be empty or missing.
     * @param build    also joins words to new phrases (智慧組詞)
     * @param quick    also 快拼, if the table is "phonetic" and the database has the index for it
     * @param sort     what the user picks often comes first (選字排序)
     * @param near     also the unfinished codes, for a table without tones
     * @throws Failure for example {@link LimeCore#ARGUMENT}: lime-core does not know this table
     */
    @WorkerThread
    public LimeLd(File database, String table, int keyboard, boolean build, boolean quick, boolean sort, boolean near) throws Failure {
        long[] handle = new long[1];
        check(open(path(database), table.getBytes(StandardCharsets.UTF_8),
                new int[]{keyboard, build ? 1 : 0, quick ? 1 : 0, sort ? 1 : 0, near ? 1 : 0}, handle));
        this.handle = handle[0];
        this.quick = quick(this.handle);
    }

    /**
     * The most results of the next lists. A longer list starts with the same results. It never waits.
     *
     * @param most 0 is no limit
     */
    public void limit(int most) {
        synchronized (lock) {
            if (handle != 0) limit(handle, most);
        }
    }

    /**
     * The present keys. The session compares them with those that it has.
     *
     * @param keys all keys that the user typed and did not pick yet
     */
    public void type(String keys) {
        synchronized (lock) {
            if (handle == 0) return;
            if (isHeld) later = keys;
            else change(keys);
        }
    }

    /** The input ended. Two or more picks of it are a phrase, also if keys are left. */
    public void end() {
        synchronized (lock) {
            if (handle == 0) return;
            if (isHeld) {
                endsFirst = true;
                later = null;
            } else {
                change("");
            }
        }
    }

    /** Backspace on the last key also ends the open phrase in lime-core. */
    private void change(String keys) {
        int same = 0;
        while (same < typed.length() && same < keys.length() && typed.charAt(same) == keys.charAt(same)) same++;
        long result = 0;
        for (int i = typed.length(); i > same && result >>> 32 == LimeCore.OK; i--) result = backspace(handle);
        typed = keys.substring(0, same);
        if (result >>> 32 == LimeCore.OK && same < keys.length()) result = key(handle, keys.substring(same).getBytes(StandardCharsets.UTF_8));
        isWrong = result >>> 32 != LimeCore.OK;
        if (!isWrong) typed = keys;
    }

    private void goOn() {
        isHeld = false;
        if (endsFirst) change("");
        if (later != null) change(later);
        endsFirst = false;
        later = null;
    }

    /**
     * Searches for the keys of {@link #type}.
     *
     * @param show gets the complete list, which {@link #pick} needs, before this returns. lime-core can still work for the learning then.
     *             It does not run after {@link #close}.
     * @throws Failure as for {@link #search}. {@link LimeCore#OUTDATED}: the user typed during the search, or the table changed.
     */
    @WorkerThread
    public void results(Consumer<List<Found>> show) throws Failure {
        byte[][] list = new byte[1][];
        long[] revision = new long[1];
        synchronized (work) {
            if (handle == 0) return;
            synchronized (lock) {
                if (isWrong) throw new Failure((long) LimeCore.ARGUMENT << 32);
            }
            check(results(handle, list, revision, () -> {
                if (list[0] != null) show.accept(read(list[0], revision[0]));
            }));
        }
        if (list[0] == null) throw new Failure((long) LimeCore.INTERNAL << 32);
    }

    /**
     * After each write to lime.db: lime-core looks at the table and the learning now, and not at the next key. A search for this session waits
     * for it, or stops it with {@link #cancel}.
     */
    @WorkerThread
    public void lookAgain() {
        synchronized (work) {
            if (handle == 0) return;
            long result = search(handle, new byte[0], new byte[1][]);
            // The next key looks itself then.
            if (result >>> 32 != LimeCore.OK && result >>> 32 != LimeCore.CANCELLED) Log.w(TAG, "The next key looks at the changes", new Failure(result));
        }
    }

    /**
     * Before the text goes into the application. Nothing changes before {@link #confirm}, which must follow in every case.
     *
     * @param found from {@link #results}
     * @return the number for {@link #confirm}, or 0 if this list is not the present one any more
     */
    public long pick(Found found) {
        synchronized (lock) {
            long[] edit = new long[2];
            if (handle == 0 || isHeld || found.session != this || pick(handle, found.revision, found.place, edit) >>> 32 != LimeCore.OK) return 0;
            isHeld = true;
            picked = (int) edit[1];
            return edit[0];
        }
    }

    /** @param applied false if the text is not in the application. Then its keys stay. */
    public void confirm(long action, boolean applied) {
        synchronized (lock) {
            if (handle == 0 || !isHeld) return;
            isWrong = confirm(handle, action, applied) >>> 32 != LimeCore.OK;
            if (applied && !isWrong) typed = typed.substring(Math.min(picked, typed.length()));
            goOn();
        }
    }

    /**
     * The phrases that ended.
     *
     * @param options the switches of the user that are off: {@link LimeLearn#KNOWN_ONLY} and the others
     * @return null if there are none to take
     */
    @Nullable
    public LimeLearn finish(int options) {
        synchronized (lock) {
            long[] values = new long[2];
            if (handle == 0) return null;
            long result = finish(handle, options, values);
            if (values[1] > 0) Log.w(TAG, values[1] + " phrases were lost");
            if (result >>> 32 == LimeCore.OK && values[0] != 0) return new LimeLearn(values[0]);
            Log.w(TAG, "No phrases", new Failure(result));
            return null;
        }
    }

    /**
     * A search that knows nothing of {@link #type}. Never use both in one session.
     *
     * @param keys all keys that the user typed and did not pick yet
     * @return the complete list, or null after {@link #close}
     * @throws Failure for example {@link LimeCore#DATABASE_BUSY}, {@link LimeCore#CANCELLED} and {@link LimeCore#OUTDATED}
     */
    @Nullable
    @WorkerThread
    public List<Found> search(String keys) throws Failure {
        byte[][] list = new byte[1][];
        synchronized (work) {
            if (handle == 0) return null;
            check(search(handle, keys.getBytes(StandardCharsets.UTF_8), list));
        }
        if (list[0] == null) throw new Failure((long) LimeCore.INTERNAL << 32);
        return read(list[0], 0);
    }

    private List<Found> read(byte[] list, long revision) {
        List<Found> found = new ArrayList<>();
        for (ByteBuffer next = ByteBuffer.wrap(list); next.hasRemaining(); ) {
            int size = next.getShort() & 0xFFFF, taken = next.getShort() & 0xFFFF, sources = next.get(), flags = next.get();
            int[] cuts = new int[next.get() & 0xFF];
            int length = next.getShort() & 0xFFFF;
            for (int i = 0; i < cuts.length; i++) cuts[i] = next.get() & 0xFF;
            String text = new String(list, next.position(), size, StandardCharsets.UTF_8);
            String code = new String(list, next.position() + size, length, StandardCharsets.UTF_8);
            found.add(new Found(this, revision, found.size(), text, taken, sources, flags, cuts, code));
            next.position(next.position() + size + length);
        }
        return found;
    }

    /** Stops the searches that have started. It never waits, and a later search is normal. */
    public void cancel() {
        synchronized (lock) {
            if (handle != 0) cancel(handle);
        }
    }

    /** After an import or an edit. lime-core finds most changes itself, but not a longer code in a table of the same size. It never waits. */
    public void tableChanged() {
        synchronized (lock) {
            if (handle != 0) tableChanged(handle);
        }
    }

    /** Frees the memory of the search after {@link #end}. It waits for a search, and does nothing if the next input is there already. */
    @WorkerThread
    public void freeMemory() {
        synchronized (work) {
            synchronized (lock) {
                // lime-core would forget the keys of the next input.
                if (handle == 0 || isHeld || !typed.isEmpty()) return;
                isHeld = true;
            }
            endInput(handle);
            synchronized (lock) {
                goOn();
            }
        }
    }

    /**
     * Afterwards, another function can use the learning file. It waits for the end of a search, which it stops. Call {@link #end} and
     * {@link #finish} before it, or the phrases are lost.
     */
    public void close() {
        cancel();
        synchronized (work) {
            long last;
            synchronized (lock) {
                last = handle;
                handle = 0;
            }
            if (last != 0) close(last);
        }
    }

    static byte[] path(File file) {
        return file.getAbsolutePath().getBytes(StandardCharsets.UTF_8);
    }

    static void check(long codes) throws Failure {
        if (codes >>> 32 != LimeCore.OK) throw new Failure(codes);
    }

    private static native long open(byte[] database, byte[] table, int[] numbers, long[] handle);

    private static native void limit(long handle, int most);

    private static native int quick(long handle);

    private static native long key(long handle, byte[] keys);

    private static native long backspace(long handle);

    private static native long results(long handle, byte[][] list, long[] revision, Runnable show);

    private static native long pick(long handle, long revision, int place, long[] edit);

    private static native long confirm(long handle, long action, boolean applied);

    private static native long finish(long handle, int options, long[] values);

    private static native long search(long handle, byte[] keys, byte[][] list);

    private static native void cancel(long handle);

    private static native void tableChanged(long handle);

    private static native void endInput(long handle);

    private static native void close(long handle);
}

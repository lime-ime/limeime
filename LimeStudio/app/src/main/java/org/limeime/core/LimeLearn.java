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

import androidx.annotation.WorkerThread;

import java.io.File;
import java.nio.charset.StandardCharsets;

/**
 * Phrases that wait for lime.db. The rules are in native/lime-core/include/lime_learn.h. LimeLearn.swift is the same for iOS.
 * <p>
 * An open {@link LimeLd} does not disturb it. Call {@link #free} at the end.
 */
public final class LimeLearn {
    static {
        System.loadLibrary("limecore");
    }

    /** The switches of the user that are off, as a sum: 自動學習新詞, 啟動自建關聯字 and 啟動選取排序 */
    public static final int KNOWN_ONLY = 1, NO_PAIRS = 2, NO_ORDER = 4;

    private long handle;

    LimeLearn(long handle) {
        this.handle = handle;
    }

    /**
     * For phrases that no session has.
     *
     * @param database the live lime.db
     * @param options  {@link #KNOWN_ONLY} and the others
     */
    @WorkerThread
    public static LimeLearn open(File database, int options) throws LimeLd.Failure {
        long[] handle = new long[1];
        LimeLd.check(open(LimeLd.path(database), options, handle));
        return new LimeLearn(handle[0]);
    }

    /**
     * One use of a phrase that no session knows. lime-core decides which text counts, and another one has no effect.
     *
     * @param picked the user picked this text from a list. False: LIME joined it.
     * @return false if lime-core cannot keep it
     */
    public synchronized boolean addPhrase(String phrase, boolean picked) {
        return handle != 0 && phrase(handle, phrase.getBytes(StandardCharsets.UTF_8), picked) >>> 32 == LimeCore.OK;
    }

    /**
     * One use of a pair: the user committed {@code second} after {@code first}. The use of a pair that the user deleted has no effect.
     *
     * @param first the complete text before. Of 3C店, lime-core takes 店.
     * @return false if lime-core cannot keep it
     */
    public synchronized boolean addPair(String first, String second) {
        return handle != 0 && pair(handle, first.getBytes(StandardCharsets.UTF_8), second.getBytes(StandardCharsets.UTF_8)) >>> 32 == LimeCore.OK;
    }

    /**
     * One use of a word in the lists of all its codes, as LIME 6 on Android counts a pick. For one pick it is this or {@link #addPlace}.
     *
     * @param code the one of the picked row in the table, and not the typed keys
     */
    public synchronized boolean addWord(String table, String code, String word) {
        return place(table, code, word, true);
    }

    /**
     * One use of one row of an input table, for the order of the list of its code. LIME needs it for the starts of a phrase that it built.
     *
     * @param code the one of the row in the table, and not the typed keys. Another code has no effect.
     */
    public synchronized boolean addPlace(String table, String code, String word) {
        return place(table, code, word, false);
    }

    private boolean place(String table, String code, String word, boolean all) {
        return handle != 0 && place(handle, table.getBytes(StandardCharsets.UTF_8), code.getBytes(StandardCharsets.UTF_8),
                word.getBytes(StandardCharsets.UTF_8), all) >>> 32 == LimeCore.OK;
    }

    /**
     * The user corrected a record, so its uses go with it. After the change of the row.
     *
     * @param table an input table, and the texts are the code and the word. "": the two texts of a pair. The old pair is deleted then, and
     *              the new one belongs to the user.
     */
    @WorkerThread
    public static void move(File database, String table, String oldFirst, String oldSecond, String newFirst, String newSecond) throws LimeLd.Failure {
        byte[][] texts = new byte[5][];
        String[] all = {table, oldFirst, oldSecond, newFirst, newSecond};
        for (int i = 0; i < all.length; i++) texts[i] = all[i].getBytes(StandardCharsets.UTF_8);
        LimeLd.check(move(LimeLd.path(database), texts));
    }

    /** The learned rows of one table go. It opens the file, so not inside a transaction of LIME. See lime_learning_forget_table. */
    @WorkerThread
    public static void forgetTable(File database, String table) throws LimeLd.Failure {
        LimeLd.check(tableCall(0, LimeLd.path(database), table.getBytes(StandardCharsets.UTF_8)));
    }

    /** The user installed or removed the input method of this table. After the commit of the change. See lime_table_decide. */
    @WorkerThread
    public static void decideTable(File database, String table, boolean removed) throws LimeLd.Failure {
        LimeLd.check(tableCall(removed ? 2 : 1, LimeLd.path(database), table.getBytes(StandardCharsets.UTF_8)));
    }

    /** LIME changed learned data with its own SQL. See lime_data_changed. */
    @WorkerThread
    public static void dataChanged(File database) throws LimeLd.Failure {
        LimeLd.check(tableCall(3, LimeLd.path(database), new byte[0]));
    }

    /**
     * Writes all phrases in one transaction, or none.
     *
     * @throws LimeLd.Failure {@link LimeCore#OUTDATED}: a restore came after these inputs, so {@link #free} it. After each other error, a
     *                        later try is possible. No phrase counts two times.
     */
    @WorkerThread
    public synchronized void apply(File database) throws LimeLd.Failure {
        if (handle != 0) LimeLd.check(apply(LimeLd.path(database), handle));
    }

    public synchronized void free() {
        long last = handle;
        handle = 0;
        if (last != 0) free(last);
    }

    private static native long open(byte[] database, int options, long[] handle);

    private static native long phrase(long handle, byte[] phrase, boolean picked);

    private static native long pair(long handle, byte[] first, byte[] second);

    private static native long place(long handle, byte[] table, byte[] code, byte[] word, boolean all);

    private static native long move(byte[] database, byte[][] texts);

    private static native long apply(byte[] database, long handle);

    private static native long tableCall(int call, byte[] database, byte[] table);

    private static native void free(long handle);
}

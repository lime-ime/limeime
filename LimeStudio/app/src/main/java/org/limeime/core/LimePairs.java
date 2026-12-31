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
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;

/**
 * The pairs of the user in lime.db: a text and the text that follows it. The rules are in native/lime-core/include/lime_pairs.h.
 * {@link LimeLearn#addPair} counts the uses, and {@link LimeNext} reads the pairs itself.
 */
@WorkerThread
public final class LimePairs {
    /** The states of a {@link Pair} */
    public static final int LEARNED = 0, OF_USER = 1, REMOVED = 2;

    static {
        System.loadLibrary("limecore");
    }

    private LimePairs() {
    }

    public static final class Pair {
        public final String first, second;
        public final int uses, state;

        private Pair(String first, String second, int uses, int state) {
            this.first = first;
            this.second = second;
            this.uses = uses;
            this.state = state;
        }

        @Override
        public String toString() {
            return first + "/" + second + "/" + uses + "/" + state;
        }
    }

    /** All pairs that the user used, added or deleted, in the order of their texts */
    public static List<Pair> list(File database) throws LimeLd.Failure {
        byte[][] list = new byte[1][];
        LimeLd.check(list(LimeLd.path(database), list));
        if (list[0] == null) throw new LimeLd.Failure((long) LimeCore.INTERNAL << 32);
        List<Pair> pairs = new ArrayList<>();
        for (ByteBuffer next = ByteBuffer.wrap(list[0]); next.hasRemaining(); ) {
            int first = next.getShort() & 0xFFFF, second = next.getShort() & 0xFFFF, uses = next.getInt(), state = next.get();
            pairs.add(new Pair(new String(list[0], next.position(), first, StandardCharsets.UTF_8),
                    new String(list[0], next.position() + first, second, StandardCharsets.UTF_8), uses, state));
            next.position(next.position() + first + second);
        }
        return pairs;
    }

    /** Also for a pair of the language model. Only {@link #allow} brings it back, and a use does not. */
    public static void remove(File database, String first, String second) throws LimeLd.Failure {
        LimeLd.check(change(LimeLd.path(database), utf8(first), utf8(second), 0));
    }

    /**
     * Takes back {@link #remove}.
     *
     * @param isNew the user adds the pair, so it is in the next words without a use too
     * @throws LimeLd.Failure {@link LimeCore#ARGUMENT}: a text is empty, longer than 64 characters, or starts with a sign that lime-core needs
     */
    public static void allow(File database, String first, String second, boolean isNew) throws LimeLd.Failure {
        LimeLd.check(change(LimeLd.path(database), utf8(first), utf8(second), isNew ? 2 : 1));
    }

    /** Takes back each {@link #remove} of a pair that the model of {@code supplied} has. Each other deletion stays. */
    public static void restore(File database, File supplied) throws LimeLd.Failure {
        LimeLd.check(restore(LimeLd.path(database), LimeLd.path(supplied)));
    }

    /** Forgets all uses and the added pairs. LIME can learn them again, and only what the user deleted with {@link #remove} stays away. */
    public static void clear(File database) throws LimeLd.Failure {
        LimeLd.check(empty(LimeLd.path(database)));
    }

    private static byte[] utf8(String text) {
        return text.getBytes(StandardCharsets.UTF_8);
    }

    private static native long list(byte[] database, byte[][] list);

    private static native long empty(byte[] database);

    private static native long restore(byte[] database, byte[] supplied);

    private static native long change(byte[] database, byte[] first, byte[] second, int kind);
}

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

import androidx.annotation.Nullable;
import androidx.annotation.WorkerThread;

import java.io.File;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;

/**
 * The words that can follow a committed text, from the language model, the learning and the pairs of the user in lime.db. The rules are in
 * native/lime-core/include/lime_next.h. LimeNext.swift is the same for iOS.
 * <p>
 * It writes nothing. {@link #close} it before the file is replaced. After that, {@link #words} gives null.
 */
public final class LimeNext {
    /** The kinds of a {@link Word}, as a sum */
    public static final int LEARNED = 1, OWN = 2, COMPLETION = 4, FOLLOWING = 8;

    static {
        System.loadLibrary("limecore");
    }

    /** One result. It continues the last {@code before} characters of the text. */
    public static final class Word {
        public final String text;
        public final int before, kind;

        public Word(String text, int before, int kind) {
            this.text = text;
            this.before = before;
            this.kind = kind;
        }

        @Override
        public String toString() {
            return text + "/" + before + "/" + kind;
        }
    }

    private long handle;

    /** @param database the live lime.db */
    public LimeNext(File database) throws LimeLd.Failure {
        long[] handle = new long[1];
        LimeLd.check(open(LimeLd.path(database), handle));
        this.handle = handle[0];
    }

    /**
     * @param text  the text before the cursor, before a 繁簡 conversion. Only the last 8 Chinese characters have an effect.
     * @param last  the number of characters of the last commit
     * @param limit 1 to 1,000
     */
    @Nullable
    @WorkerThread
    public synchronized List<Word> words(String text, int last, int limit) throws LimeLd.Failure {
        if (handle == 0) return null;
        byte[][] list = new byte[1][];
        LimeLd.check(words(handle, text.getBytes(StandardCharsets.UTF_8), last, limit, list));
        if (list[0] == null) throw new LimeLd.Failure((long) LimeCore.INTERNAL << 32);
        List<Word> found = new ArrayList<>();
        for (ByteBuffer next = ByteBuffer.wrap(list[0]); next.hasRemaining(); ) {
            int size = next.getShort() & 0xFFFF, before = next.get(), kind = next.get();
            found.add(new Word(new String(list[0], next.position(), size, StandardCharsets.UTF_8), before, kind));
            next.position(next.position() + size);
        }
        return found;
    }

    public synchronized void close() {
        if (handle != 0) close(handle);
        handle = 0;
    }

    private static native long open(byte[] database, long[] handle);

    private static native long words(long handle, byte[] text, int last, int limit, byte[][] list);

    private static native void close(long handle);
}

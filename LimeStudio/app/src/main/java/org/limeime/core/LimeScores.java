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
import java.util.Collections;

/**
 * The scores of characters for an import without them, calculated from the language model. The rules are in
 * native/lime-core/include/lime_files.h ({@code lime_scores_open}). LimeScores in LimeCore.swift is the same for iOS.
 */
public final class LimeScores implements AutoCloseable {
    static {
        System.loadLibrary("limecore");
    }

    private long scores;

    /**
     * It reads the whole model one time, so open it once for an import, and not on the main thread. The file is closed after it.
     *
     * @param database a {@code lime.db} with the model
     */
    @WorkerThread
    public LimeScores(File database) throws LimeCore.Failure {
        long[] handle = {0};
        new LimeCore.Result(open(database.getAbsolutePath().getBytes(StandardCharsets.UTF_8), handle), Collections.emptyList()).orThrow();
        scores = handle[0];
    }

    /** @param character exactly one. An unknown one has 0. */
    public synchronized int score(String character) {
        return scores == 0 ? 0 : get(scores, character.getBytes(StandardCharsets.UTF_8));
    }

    @Override
    public synchronized void close() {
        close(scores);
        scores = 0;
    }

    private static native long open(byte[] database, long[] handle);

    private static native int get(long scores, byte[] character);

    private static native void close(long scores);
}

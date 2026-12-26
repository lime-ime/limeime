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
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

/**
 * The files of lime-core: conversion, merge and backup. The rules are in native/lime-core/include/lime_files.h.
 * <p>
 * <b>Give only private copies that nothing has open.</b> lime-core has its own SQLite. Two copies of SQLite on one
 * live file can damage it. After an error, delete the copies. Only {@link #settleLearning} and {@link #restored} get the live file.
 * <p>
 * Only {@link org.limeime.limedb.FirstStart}, {@link org.limeime.limedb.LdSearch} and the tests call it.
 */
@WorkerThread
public final class LimeCore {
    public static final int OK = 0;
    /** The database of LIME is busy. Only for {@link LimeLd}. */
    public static final int BUSY = 1;
    /** Only for {@link #settle} and {@link LimeLearn} */
    public static final int NO_DATABASE = 2;
    public static final int IO = 3;
    public static final int DISK_FULL = 4;
    public static final int NOT_BACKUP = 5;
    public static final int DAMAGED = 6;
    public static final int NEWER = 7;
    public static final int UNSAFE = 8;
    public static final int TOO_LARGE = 9;
    public static final int OTHER_SCHEMA = 10;
    public static final int DATABASE_BUSY = 11;
    public static final int SQLITE = 12;
    public static final int READ_ONLY = 16;
    public static final int CANCELLED = 17;
    public static final int ARGUMENT = 18;
    public static final int SAME_PRODUCT = 19;
    public static final int OUTDATED = 20;
    /** Our own code gave an error to lime-core. Only for {@link LimeLd}. */
    public static final int HOST = 22;
    /** Not possible on Android: the SQLite is inside lime-core. */
    public static final int OLD_SQLITE = 23;
    public static final int INTERNAL = 100;

    public static final int PART_PACKAGE = 4;
    public static final int PART_ROWS = 5;

    public static final int STATUS_DONE = 0;
    public static final int STATUS_FAILED = 1;
    public static final int STATUS_KEPT = 2;
    public static final int STATUS_IGNORED = 3;
    public static final int STATUS_ABSENT = 5;
    public static final int STATUS_PARTIAL = 6;

    /** The numbers of lime_core_jni.c. */
    private static final int MERGE = 1, WRITE_PACKAGE = 4, UPDATE_LEARNING = 5, SETTLE = 6, RESTORED = 7, RENEW_MODEL = 8;

    static {
        System.loadLibrary("limecore");
    }

    private LimeCore() {
    }

    public interface Progress {
        /** @return false to stop the work. The result is then {@link #CANCELLED}. */
        boolean onProgress(int phase, long done, long total);
    }

    /** One line of the report, for a file or a table. */
    public static final class Line {
        public final int part, status;
        public final String name, detail;
        public final long added, changed, skipped;

        private Line(int part, int status, String name, long added, long changed, long skipped, String detail) {
            this.part = part;
            this.status = status;
            this.name = name;
            this.added = added;
            this.changed = changed;
            this.skipped = skipped;
            this.detail = detail;
        }

        @Override
        public String toString() {
            return part + "/" + status + " " + name + " +" + added + " ~" + changed + " -" + skipped + " " + detail;
        }
    }

    public static final class Result {
        /** One of the codes of this class. {@code sqlite} is the code of SQLite, or 0. */
        public final int code, sqlite;
        public final List<Line> lines;

        Result(long codes, List<Line> lines) {
            code = (int) (codes >>> 32);
            sqlite = (int) codes;
            this.lines = Collections.unmodifiableList(lines);
        }

        public Result orThrow() throws Failure {
            if (code != OK) throw new Failure(this);
            return this;
        }

        @Override
        public String toString() {
            return code + " (SQLite " + sqlite + ") " + lines;
        }
    }

    public static final class Failure extends IOException {
        public final Result result;

        private Failure(Result result) {
            super("lime-core: " + result);
            this.result = result;
        }
    }

    // `database` is always lime.db with the tables, the language model and the learning inside. LIME can have it open: both use the
    // SQLite of lime-core.

    /**
     * Brings the learned words of the tables into {@code ngram} of the live database, in one transaction. It makes {@code ngram} in a
     * database of LIME 6. Call it after each import of a table, and before the new search is used for the first time. A word that the
     * user removed stays away. A second call changes nothing. {@link #STATUS_PARTIAL} is no error: some words of the tables stay out.
     */
    @WorkerThread
    public static Result updateLearning(File database, @Nullable Progress progress) {
        return call(UPDATE_LEARNING, progress, database);
    }

    /**
     * Adds or replaces the supplied rows of the language model, and leaves the table {@code related} as it is, because the next words come
     * from the model. It never changes what the user learned, added, edited or removed. It works on the live database in many short transactions, with a pause after each, and the next call goes on
     * after a stop.
     *
     * @param supplied the {@code lime.db} that comes with LIME, never one of a user
     */
    @WorkerThread
    public static Result renewModel(File database, File supplied, @Nullable Progress progress) {
        return call(RENEW_MODEL, progress, database, supplied);
    }

    /**
     * Merges a backup of DIME into a private copy that nobody has open. {@code folder} exists, and lime-core makes its own folder in it.
     * A backup of LIME gives {@link #SAME_PRODUCT}, because it needs the full restore.
     */
    @WorkerThread
    public static Result merge(File database, File backup, File folder, @Nullable Progress progress) {
        return call(MERGE, progress, database, backup, folder);
    }

    /**
     * Writes a backup of the live database without the supplied rows of the model. {@code output} must not exist.
     *
     * @param settings a file with the settings, or null
     */
    @WorkerThread
    public static Result writePackage(File database, @Nullable File settings, File output, @Nullable Progress progress) {
        return call(WRITE_PACKAGE, progress, database, settings, output);
    }

    /**
     * Finishes what a stop of LIME left in the journal or in the WAL file, so that the one file is complete. Call it before a copy or a
     * replacement of the file without SQLite, after all connections are closed. {@link #DATABASE_BUSY}: one is still open.
     */
    @WorkerThread
    public static Result settle(File database) {
        return call(SETTLE, null, database);
    }

    /**
     * For a restored database, before {@code copy} takes the place of {@code live}. What was typed before the restore then does not come
     * into it. {@code live} can be missing.
     */
    @WorkerThread
    public static Result restored(File copy, File live) {
        return call(RESTORED, null, copy, live);
    }

    private static Result call(int function, @Nullable Progress progress, File... files) {
        byte[][] paths = new byte[files.length][];
        for (int i = 0; i < files.length; i++) {
            if (files[i] != null) paths[i] = files[i].getAbsolutePath().getBytes(StandardCharsets.UTF_8);
        }
        Call call = new Call(progress);
        return new Result(run(function, paths, call), call.lines);
    }

    /** lime_core_jni.c calls these two methods by their names, so proguard-rules.pro keeps them. */
    private static final class Call {
        private final Progress progress;
        private final List<Line> lines = new ArrayList<>();

        private Call(Progress progress) {
            this.progress = progress;
        }

        @SuppressWarnings("unused")
        private boolean progress(int phase, long done, long total) {
            return progress == null || progress.onProgress(phase, done, total);
        }

        @SuppressWarnings("unused")
        private void line(int part, int status, byte[] name, long added, long changed, long skipped, byte[] detail) {
            lines.add(new Line(part, status, new String(name, StandardCharsets.UTF_8), added, changed, skipped,
                    new String(detail, StandardCharsets.UTF_8)));
        }
    }

    private static native long run(int function, byte[][] paths, Call call);
}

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

import android.content.Context;
import android.content.pm.PackageManager;
import android.database.Cursor;
import android.util.Log;

import androidx.annotation.Nullable;
import androidx.annotation.VisibleForTesting;
import androidx.annotation.WorkerThread;

import org.limeime.R;
import org.sqlite.database.SQLException;
import org.sqlite.database.sqlite.SQLiteDatabase;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;

/**
 * The {@code lime.db} that comes with LIME, the file of scripts/phone_database.py: the keyboards, the English words and the language model
 * in {@code ngram}. SuppliedDatabase in FirstStart.swift is the same for iOS.
 */
public final class SuppliedDatabase {
    private static final String TAG = "SuppliedDatabase";
    /** lime-core needs a normal file, not one in the APK. It exists only until the first start used it. Android makes no backup of it. */
    private static final String COPY = "supplied.db";
    /** The time of the installation, and the number of the model in it */
    private static final String NOTE = "supplied_model";

    /** The tests give another file. */
    @Nullable
    private static volatile File testFile;
    /** {@code ngram_data}, a larger number for each new model. Before {@link #prepare} it can be the one of the LIME before an update. */
    private static volatile int modelVersion = 1;

    /** {@code words_data}, a larger number for each new list of English words. 0: the supplied file has none. */
    private static volatile int wordsNumber;

    private SuppliedDatabase() {
    }

    static int wordsNumber() {
        return wordsNumber;
    }

    static int modelVersion() {
        return modelVersion;
    }

    static InputStream open(Context context) throws IOException {
        File file = testFile;
        if (file != null) return new FileInputStream(file);
        return context.getAssets().open("lime.db");
    }

    static void copyTo(Context context, File target) throws IOException {
        try (InputStream input = open(context); OutputStream output = new FileOutputStream(target)) {
            LimeDatabaseFile.copy(input, output);
        }
    }

    /** What the last {@link #prepare} found. It reads only a small file, so each thread can call it. */
    static void load(Context context) {
        if (testFile != null) return;
        read(note(context));
    }

    private static void read(String[] note) {
        if (note.length < 2) return;
        modelVersion = Integer.parseInt(note[1]);
        wordsNumber = note.length > 2 ? Integer.parseInt(note[2]) : 0;
    }

    /** After an update of LIME, it looks for the number of the model. */
    @WorkerThread
    static synchronized void prepare(Context context) throws IOException {
        if (testFile != null) return;
        String[] note = note(context);
        if (note.length >= 2 && note[0].equals(String.valueOf(installed(context)))) {
            read(note);
            return;
        }
        File copy = newCopy(context);
        modelVersion = readModelVersion(copy);
        wordsNumber = readWordsNumber(copy);
        File file = new File(context.getNoBackupFilesDir(), NOTE), next = new File(file.getPath() + ".new");
        try (OutputStream output = new FileOutputStream(next)) {
            output.write((installed(context) + " " + modelVersion + " " + wordsNumber).getBytes(StandardCharsets.UTF_8));
        }
        LimeDatabaseFile.replace(next, file);
    }

    /** A complete copy for lime-core. Call {@link #deleteCopy} when the work is done. */
    @WorkerThread
    static synchronized File file(Context context) throws IOException {
        prepare(context); // A copy of an older LIME can be there.
        File file = testFile;
        if (file != null) return file;
        File copy = new File(context.getNoBackupFilesDir(), COPY);
        return copy.exists() ? copy : newCopy(context);
    }

    static synchronized void deleteCopy(Context context) {
        LimeDatabaseFile.delete(new File(context.getNoBackupFilesDir(), COPY));
    }

    private static File newCopy(Context context) throws IOException {
        File copy = new File(context.getNoBackupFilesDir(), COPY), next = new File(copy.getPath() + ".new");
        try {
            copyTo(context, next);
            LimeDatabaseFile.replace(next, copy); // In one step, so a stop never leaves a part of it.
        } finally {
            LimeDatabaseFile.delete(next);
        }
        return copy;
    }

    private static String[] note(Context context) {
        File file = new File(context.getNoBackupFilesDir(), NOTE);
        if (!file.exists()) return new String[0];
        try (InputStream input = new FileInputStream(file)) {
            byte[] bytes = new byte[64];
            int count = input.read(bytes);
            String text = count > 0 ? new String(bytes, 0, count, StandardCharsets.UTF_8) : "";
            return text.matches("\\d{1,19} \\d{1,9}( \\d{1,9})?") ? text.split(" ") : new String[0];
        } catch (IOException e) {
            Log.w(TAG, "Cannot read the number of the model", e);
            return new String[0];
        }
    }

    private static long installed(Context context) throws IOException {
        try {
            return context.getPackageManager().getPackageInfo(context.getPackageName(), 0).lastUpdateTime;
        } catch (PackageManager.NameNotFoundException e) {
            throw new IOException(e);
        }
    }

    private static int readModelVersion(File file) throws IOException {
        try (SQLiteDatabase db = LimeDatabaseFile.open(file);
             Cursor row = db.rawQuery("SELECT CAST(value AS INTEGER) FROM metadata WHERE key='ngram_data'", null)) {
            if (row.moveToFirst() && row.getInt(0) > 0) return row.getInt(0);
        } catch (SQLException e) {
            throw new IOException("cannot read the model in the supplied database", e);
        }
        throw new IOException("the supplied database has no model");
    }

    private static int readWordsNumber(File file) throws IOException {
        try (SQLiteDatabase db = LimeDatabaseFile.open(file);
             Cursor row = db.rawQuery("SELECT CAST(value AS INTEGER) FROM metadata WHERE key='words_data'", null)) {
            return row.moveToFirst() ? row.getInt(0) : 0;
        } catch (SQLException e) {
            throw new IOException("cannot read the words in the supplied database", e);
        }
    }

    /** @param file null: the one of this build */
    @VisibleForTesting
    public static synchronized void setForTesting(@Nullable File file) throws IOException {
        testFile = file;
        modelVersion = file == null ? 1 : readModelVersion(file);
        wordsNumber = file == null ? 0 : readWordsNumber(file);
    }
}

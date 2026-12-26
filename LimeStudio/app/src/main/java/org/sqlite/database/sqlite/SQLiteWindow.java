/*
 * Part of LIME (http://github.com/lime-ime/limeime/), GPL version 3 or later. This class is new, and it is not from the bindings.
 */
package org.sqlite.database.sqlite;

import android.database.Cursor;

import java.nio.charset.StandardCharsets;

/**
 * Some rows of a result, in place of {@code android.database.CursorWindow}. That one needs several calls between C and Java for each
 * value, and here one call brings all rows. The conversions between types are the ones of Android.
 */
public final class SQLiteWindow {
    /** lime_sqlite_jni.c sets them. A cell has its type, and its number, or the place of its text or blob in {@link #mBytes}. */
    private byte[] mTypes = {};
    private long[] mValues = {};
    private byte[] mBytes = {};
    private int mRows, mColumns;
    private int mStart;

    void clear() {
        mTypes = new byte[0];
        mValues = new long[0];
        mBytes = mTypes;
        mRows = 0;
        mColumns = 0;
        mStart = 0;
    }

    int getNumRows() {
        return mRows;
    }

    int getStartPosition() {
        return mStart;
    }

    void setStartPosition(int position) {
        mStart = position;
    }

    private int cell(int row, int column) {
        int inside = row - mStart;
        if (inside < 0 || inside >= mRows || column < 0 || column >= mColumns) {
            throw new IllegalStateException("Couldn't read row " + row + ", col " + column + " from a result with " + mRows
                    + " rows from " + mStart + " and " + mColumns + " columns.");
        }
        return inside * mColumns + column;
    }

    /** One of the types of {@link Cursor}. */
    int getType(int row, int column) {
        return mTypes[cell(row, column)];
    }

    private int offset(int cell) {
        return (int) (mValues[cell] >>> 32);
    }

    private int length(int cell) {
        return (int) mValues[cell];
    }

    String getString(int row, int column) {
        int cell = cell(row, column);
        switch (mTypes[cell]) {
            case Cursor.FIELD_TYPE_STRING:
                return new String(mBytes, offset(cell), length(cell), StandardCharsets.UTF_8);
            case Cursor.FIELD_TYPE_INTEGER:
                return Long.toString(mValues[cell]);
            case Cursor.FIELD_TYPE_FLOAT:
                return nativeFormat(Double.longBitsToDouble(mValues[cell]));
            case Cursor.FIELD_TYPE_BLOB:
                throw new SQLiteException("Unable to convert BLOB to string");
            default:
                return null;
        }
    }

    long getLong(int row, int column) {
        int cell = cell(row, column);
        switch (mTypes[cell]) {
            case Cursor.FIELD_TYPE_STRING:
                return nativeLong(getString(row, column));
            case Cursor.FIELD_TYPE_INTEGER:
                return mValues[cell];
            case Cursor.FIELD_TYPE_FLOAT:
                return (long) Double.longBitsToDouble(mValues[cell]);
            case Cursor.FIELD_TYPE_BLOB:
                throw new SQLiteException("Unable to convert BLOB to long");
            default:
                return 0;
        }
    }

    double getDouble(int row, int column) {
        int cell = cell(row, column);
        switch (mTypes[cell]) {
            case Cursor.FIELD_TYPE_STRING:
                return nativeDouble(getString(row, column));
            case Cursor.FIELD_TYPE_INTEGER:
                return mValues[cell];
            case Cursor.FIELD_TYPE_FLOAT:
                return Double.longBitsToDouble(mValues[cell]);
            case Cursor.FIELD_TYPE_BLOB:
                throw new SQLiteException("Unable to convert BLOB to double");
            default:
                return 0;
        }
    }

    /** As on Android, a text comes with a zero byte at its end. */
    byte[] getBlob(int row, int column) {
        int cell = cell(row, column);
        switch (mTypes[cell]) {
            case Cursor.FIELD_TYPE_STRING:
            case Cursor.FIELD_TYPE_BLOB:
                boolean isText = mTypes[cell] == Cursor.FIELD_TYPE_STRING;
                byte[] bytes = new byte[length(cell) + (isText ? 1 : 0)];
                System.arraycopy(mBytes, offset(cell), bytes, 0, length(cell));
                return bytes;
            case Cursor.FIELD_TYPE_INTEGER:
                throw new SQLiteException("INTEGER data in getBlob");
            case Cursor.FIELD_TYPE_FLOAT:
                throw new SQLiteException("FLOAT data in getBlob");
            default:
                return null;
        }
    }

    /** The functions of C that Android uses: printf with %g, strtoll with the base 0, and strtod. */
    private static native String nativeFormat(double value);

    private static native long nativeLong(String text);

    private static native double nativeDouble(String text);
}

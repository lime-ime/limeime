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

/**
 * The list of the related words that came from us. lime-core writes it, and finds with it what the user edited or deleted.
 * It must always describe the rows of {@code related}, so both change in one transaction. See LIME7.md.
 *
 * <p>LIME 6 has no list. Without the switch of {@link FirstStart} and without a list, nothing here happens.
 */
final class RelatedList {
    private static final String TABLE = "lime_related_base";
    private static final String COLUMNS = "(part INTEGER PRIMARY KEY, data BLOB NOT NULL)";

    private RelatedList() {
    }

    /** After the rows came from the attached {@code sourceDB}. A file without a list leaves an empty one. */
    static void takeFromSource(SQLiteDatabase db) {
        boolean has = !LimeDatabaseFile.columns(db, "sourceDB", TABLE).isEmpty();
        if (!has && !isInUse(db)) return;
        create(db);
        if (has) db.execSQL("INSERT INTO main." + TABLE + "(part,data) SELECT part,data FROM sourceDB." + TABLE);
    }

    /** After the rows came from a text, or are gone. The empty table tells lime-core that they are not from its update. */
    static void empty(SQLiteDatabase db) {
        if (isInUse(db)) create(db);
    }

    /** After the rows went into the attached {@code sourceDB} */
    static void copyToSource(SQLiteDatabase db) {
        if (LimeDatabaseFile.columns(db, TABLE).isEmpty()) return;
        db.execSQL("CREATE TABLE IF NOT EXISTS sourceDB." + TABLE + COLUMNS);
        db.execSQL("DELETE FROM sourceDB." + TABLE);
        db.execSQL("INSERT INTO sourceDB." + TABLE + "(part,data) SELECT part,data FROM main." + TABLE);
    }

    private static boolean isInUse(SQLiteDatabase db) {
        return FirstStart.enabled || !LimeDatabaseFile.columns(db, TABLE).isEmpty();
    }

    /** Never drops the table: without it, lime-core takes the rows for those of LIME 6. */
    private static void create(SQLiteDatabase db) {
        db.execSQL("CREATE TABLE IF NOT EXISTS main." + TABLE + COLUMNS);
        db.execSQL("DELETE FROM main." + TABLE);
    }
}

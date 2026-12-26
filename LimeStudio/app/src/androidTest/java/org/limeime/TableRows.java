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

package org.limeime;

import android.database.Cursor;

import org.limeime.data.Mapping;
import org.limeime.data.Related;
import org.limeime.limedb.LimeDB;

import java.util.ArrayList;
import java.util.List;

/** What a table of LIME has for one code. For the tests of the import, the backup and the learning, which need no search. */
final class TableRows {
    private TableRows() { }

    /** @return the rows of the present table in their order, with the code or with the code without tones */
    static List<Mapping> of(LimeDB db, String code) {
        List<Mapping> rows = new ArrayList<>();
        String table = db.getTableName(), text = "'" + code.replace("'", "''") + "'";
        try (Cursor cursor = db.rawQuery("SELECT _id,code,word,score,basescore FROM " + table + " WHERE word IS NOT NULL AND (code=" + text
                + " OR code3r=" + text + ") ORDER BY _id")) {
            while (cursor != null && cursor.moveToNext()) {
                Mapping row = new Mapping();
                row.setId(cursor.getString(0));
                row.setCode(cursor.getString(1));
                row.setWord(cursor.getString(2));
                row.setScore(cursor.getInt(3));
                row.setBasescore(cursor.getInt(4));
                row.setExactMatchToCodeRecord();
                rows.add(row);
            }
        }
        return rows;
    }

    /** A pair of the user on the page of the related words, from lime-core or, after an import, from {@code related}. */
    static Related pair(LimeDB db, String first, String second) {
        for (Related one : db.getRelated(null, 0, 0)) if (first.equals(one.getPword()) && second.equals(one.getCword())) return one;
        return null;
    }
}

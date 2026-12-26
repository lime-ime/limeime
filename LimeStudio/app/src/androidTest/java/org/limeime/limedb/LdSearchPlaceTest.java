package org.limeime.limedb;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;

import android.content.Context;
import android.database.Cursor;
import android.os.CancellationSignal;

import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.limeime.LdSearchTest;
import org.sqlite.database.sqlite.SQLiteDatabase;

import java.io.File;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.CyclicBarrier;
import java.util.concurrent.TimeUnit;
import java.util.function.BiFunction;

/** A pick while the database is not available waits. It is lost in no case: neither before nor after the first start. */
@RunWith(AndroidJUnit4.class)
public class LdSearchPlaceTest {
    private final Context context = InstrumentationRegistry.getInstrumentation().getTargetContext();
    private SQLiteDatabase db;
    private volatile boolean isAway;
    /** Runs in each thread at the start of its access to the database. */
    private volatile Runnable meeting = () -> { };
    private LdSearch search;

    @Before
    public void setUp() {
        File file = new File(context.getCacheDir(), "places.db");
        SQLiteDatabase.deleteDatabase(file);
        db = SQLiteDatabase.openOrCreateDatabase(file, null);
        LdSearchTest.addModel(db);
        db.setVersion(105);
        db.execSQL("CREATE TABLE phonetic(_id INTEGER PRIMARY KEY AUTOINCREMENT,code TEXT,code3r TEXT,word TEXT,score INTEGER,basescore INTEGER)");
        db.execSQL("INSERT INTO phonetic(code,code3r,word,score,basescore) VALUES('su3','su','你',4,0),('su3','su','妳',0,0),('su6','su','妳',0,0)");
        search = new LdSearch(new LdSearch.Database() {
            @Override
            public <T> T readNow(BiFunction<SQLiteDatabase, CancellationSignal, T> query) {
                if (isAway) return null;
                meeting.run();
                return query.apply(db, new CancellationSignal());
            }
        });
    }

    @After
    public void tearDown() {
        search.close();
        File file = new File(db.getPath());
        db.close();
        assertTrue(SQLiteDatabase.deleteDatabase(file));
    }

    @Test(timeout = 60000)
    public void aWaitingPickIsNeverLost() {
        List<String> scores = Arrays.asList("su3|你|4", "su3|妳|1", "su6|妳|0");
        pickWhileAway(false);
        assertEquals("the first start takes it from the score", scores, rows("SELECT code||'|'||word||'|'||score FROM phonetic ORDER BY _id"));
        assertEquals(Collections.emptyList(), places());

        db.execSQL("INSERT INTO metadata VALUES('lime_first_start','1')");
        pickWhileAway(false);
        assertEquals(scores, rows("SELECT code||'|'||word||'|'||score FROM phonetic ORDER BY _id"));
        assertEquals(Collections.singletonList("@#phonetic/su3|妳|1"), places());
        search.finishWriting();
        assertEquals("it counts once", Collections.singletonList("@#phonetic/su3|妳|1"), places());
    }

    /** A pick counts for each code of the word, with the number of the picked row. */
    @Test(timeout = 60000)
    public void aWaitingWordCountsForEachCode() {
        db.execSQL("UPDATE phonetic SET score=2 WHERE code='su3' AND word='妳'");
        pickWhileAway(true);
        assertEquals(Arrays.asList("su3|你|4", "su3|妳|3", "su6|妳|3"), rows("SELECT code||'|'||word||'|'||score FROM phonetic ORDER BY _id"));
        db.execSQL("INSERT INTO metadata VALUES('lime_first_start','1')");
        pickWhileAway(true);
        assertEquals(Arrays.asList("@#phonetic/su3|妳|1", "@#phonetic/su6|妳|1"), places());
    }

    /** The pick and the end of its input write in two threads. Until the final tests of lime-core 0.8.3, some picks counted twice. */
    @Test(timeout = 60000)
    public void aPickAtTheEndOfTheInputCountsOnce() throws Exception {
        db.execSQL("INSERT INTO metadata VALUES('lime_first_start','1')");
        CyclicBarrier both = new CyclicBarrier(2);
        for (int picks = 1; picks <= 20; picks++) {
            isAway = true;
            search.learnWord("phonetic", "su3", "你", 0);
            isAway = false;
            meeting = () -> {
                try {
                    both.await(10, TimeUnit.SECONDS);
                } catch (Exception e) {
                    throw new AssertionError(e);
                }
            };
            Thread end = new Thread(search::finishWriting);
            end.start();
            search.learnPair("甲", "乙");
            end.join();
            meeting = () -> { };
            search.finishWriting();
            assertEquals(Collections.singletonList("@#phonetic/su3|你|" + picks), places());
        }
    }

    private void pickWhileAway(boolean word) {
        List<String> before = places();
        isAway = true;
        if (word) search.learnWord("phonetic", "su3", "妳", 0);
        else search.learnPlaces("phonetic", Collections.singletonList(new String[]{"su3", "妳"}), 0);
        search.finishWriting();
        assertEquals(before, places());
        isAway = false;
        search.finishWriting();
    }

    private List<String> places() {
        return rows("SELECT context||'|'||word||'|'||userscore FROM ngram WHERE context LIKE '@#%' ORDER BY 1");
    }

    private List<String> rows(String query) {
        List<String> rows = new ArrayList<>();
        try (Cursor cursor = db.rawQuery(query, null)) {
            while (cursor.moveToNext()) rows.add(cursor.getString(0));
        }
        return rows;
    }
}

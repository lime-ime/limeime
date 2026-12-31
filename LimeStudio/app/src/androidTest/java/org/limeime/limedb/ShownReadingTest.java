package org.limeime.limedb;

import androidx.test.ext.junit.runners.AndroidJUnit4;

import org.junit.Test;
import org.junit.runner.RunWith;
import org.limeime.core.LimeLd;

import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

/**
 * The reading on the screen of 許氏 and 倚天26 comes from a result without keys that the user did not type. With this lime-core no search of
 * these keyboards puts a prediction first, so the results are made here.
 */
@RunWith(AndroidJUnit4.class)
public class ShownReadingTest {
    @Test
    public void aPredictionFirstInTheListGivesNoReading() {
        assertFalse(LimeDB.givesReading(LimeLd.UNFINISHED, 4, "su3cl3"));
        assertTrue(LimeDB.givesReading(0, 3, "su3"));
        assertTrue("the user typed all of its code", LimeDB.givesReading(LimeLd.UNFINISHED, 4, "su3c"));
    }
}

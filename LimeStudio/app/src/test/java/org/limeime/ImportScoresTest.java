package org.limeime;

import static org.junit.Assert.assertEquals;

import org.junit.Test;
import org.limeime.limedb.ImportScores;

/** The rules of CIN_LIME_SPEC 2.5.1. testImportScoresOfEachRule in LimeDBTest.swift has the same numbers. */
public class ImportScoresTest {
    private final ImportScores scores = new ImportScores();

    @Test
    public void neverMoreThanTheRowBefore() {
        assertEquals(50, absent("a", "你", 50));
        assertEquals(50, absent("a", "我", 90));
        assertEquals(70, absent("b", "我", 70));   // Another code has its own limit,
        assertEquals(30, absent("a", "的", 30));
        assertEquals(30, absent("a", "是", 90));   // also when the rows of a code stand apart.
        assertEquals(30, absent("a", "你", 50));   // The same row again.
    }

    @Test
    public void firstRowGetsAtLeastTwo() {
        assertEquals(2, absent("a", "尒", 0));
        assertEquals(2, absent("a", "你", 50));
        assertEquals(0, absent("a", "ㄅ", 0));
        assertEquals(2, absent("b", "我們", 1));
    }

    @Test
    public void characterAfterAPhraseGetsZero() {
        assertEquals(2, absent("a", "我們", 1));
        assertEquals(1, absent("a", "你們", 1));
        assertEquals(0, absent("a", "我", 90));
        assertEquals(0, absent("a", "他們", 1));
        assertEquals(50, absent("b", "你", 50));
        assertEquals(1, absent("b", "你們", 1));
        assertEquals(0, absent("b", "\uD840\uDC00", 1));   // One character, although Java counts two.
    }

    @Test
    public void scoresInTheFileNeverChange() {
        assertEquals(0, given("a", "你", 0));
        assertEquals(0, absent("a", "我", 90));
        assertEquals(700, given("a", "他", 700));
        assertEquals(0, absent("a", "的", 90));
        assertEquals(9, given("b", "我們", 9));
        assertEquals(700, given("b", "他", 700));
        assertEquals(0, absent("b", "我", 90));
        assertEquals(1, given("c", "他", 1));
        assertEquals(1, absent("c", "我", 90));
    }

    private int absent(String code, String word, int score) {
        return scores.next(code, word, false, score);
    }

    private int given(String code, String word, int score) {
        return scores.next(code, word, true, score);
    }
}

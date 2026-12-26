package org.limeime.limedb;

import static org.junit.Assert.*;

import org.junit.Test;

/** Which text in the field ends the chain of picks. The third text is always the last pick. */
public class NextWordsChainTest {
    @Test
    public void onlyAnotherTextEndsTheChain() {
        assertFalse(NextWords.endsChain("今天氣", "天氣", "氣"));
        assertFalse(NextWords.endsChain("天氣", "天氣", "氣"));
        assertTrue("letters", NextWords.endsChain("天hello氣", "天氣", "氣"));
        assertTrue("a line break", NextWords.endsChain("天\n氣", "天氣", "氣"));
        assertTrue("the first text was deleted", NextWords.endsChain("氣", "天氣", "氣"));
        assertTrue("an emoji of the panel", NextWords.endsChain("天\uD83D\uDE00氣", "天氣", "氣"));
    }

    @Test
    public void aFieldWithoutItsTextEndsNothing() {
        assertFalse(NextWords.endsChain(null, "天氣", "氣"));
        assertFalse(NextWords.endsChain("", "天氣", "氣"));
        assertFalse("the next keys are there already", NextWords.endsChain("天氣su", "天氣", "氣"));
    }

    @Test
    public void aLongTextNeedsOnlyItsEnd() {
        String shown = "一二三四五六七八九十一二三四五六七八九十甲乙";
        assertFalse(NextWords.endsChain(shown.substring(2), shown, "乙"));
        assertTrue(NextWords.endsChain("a" + shown.substring(3), shown + "丙", "乙"));
    }
}

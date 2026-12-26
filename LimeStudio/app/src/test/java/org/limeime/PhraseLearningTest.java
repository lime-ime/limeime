package org.limeime;

import org.junit.Test;
import org.limeime.data.Mapping;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;

import static org.junit.Assert.*;

public class PhraseLearningTest {
    private static Mapping row(String word, String code) {
        Mapping row = new Mapping();
        row.setId(1);
        row.setWord(word);
        row.setCode(code);
        row.setExactMatchToCodeRecord();
        return row;
    }

    @Test public void aRestOfOnlySpacesIsNoInput() {
        assertTrue(PhraseLearning.hasRemainder("su3cl3", 3));
        assertTrue(PhraseLearning.hasRemainder("suc", 2));
        assertFalse(PhraseLearning.hasRemainder("su3", 3));
        assertFalse(PhraseLearning.hasRemainder("su3 ", 3));
    }

    @Test public void partialRowsKeepPickedReadingAndOrder() {
        Mapping girl = row("女", "sm3");
        girl.setPartialMatchToCodeRecord();
        Mapping child = row("孩", "c96");
        child.setPartialMatchToCodeRecord();
        List<Mapping> rows = Arrays.asList(row("女", "bj3"), girl);
        List<String> codes = new ArrayList<>();
        PhraseLearning.learn(Arrays.asList(girl, child), true, word -> rows,
                (code, word) -> codes.add(code + word));
        assertEquals(Arrays.asList("smc9女孩", "sc女孩"), codes);
        assertSame(girl, rows.get(1));
    }

    /** The search of lime-core gives no row, but it knows the keys of each character. */
    @Test public void theTypedReadingIsBeforeTheFirstRowOfTheWord() {
        assertArrayEquals(new String[]{"5;"}, PhraseLearning.readings("長", "5;3", new int[0], true, false));
        assertArrayEquals(new String[]{"5;", "1o"}, PhraseLearning.readings("長輩", "5;3 1o4", new int[]{4, 3}, true, false));
        assertArrayEquals(new String[]{"ru", ""}, PhraseLearning.readings("𠮷野", "ruu", new int[]{2, 1}, true, true));
        assertArrayEquals(new String[]{"", ""}, PhraseLearning.readings("長輩", "51", new int[0], true, false));
        // In the other tables a digit is a key, and not a tone.
        assertArrayEquals(new String[]{"73"}, PhraseLearning.readings("他", "73", new int[]{2}, false, false));
        assertArrayEquals(new String[]{"73", "a4"}, PhraseLearning.readings("他人", "73a4", new int[]{2, 2}, false, false));

        Mapping elder = row("長", "5;3"), pair = row("長輩", "5;31o4"), good = row("好", "cl");
        elder.setId((String) null);
        elder.setReadings(new String[]{"5;"});
        pair.setId((String) null);
        pair.setReadings(new String[]{"5;", ""});
        good.setId((String) null);
        good.setReadings(new String[]{"cl"});
        List<String> codes = new ArrayList<>();
        for (Mapping first : Arrays.asList(elder, new Mapping(pair))) {
            PhraseLearning.learn(Arrays.asList(first, good), true,
                    word -> Collections.singletonList(word.equals("輩") ? row("輩", "1o4") : row(word, "t;6")),
                    (code, word) -> codes.add(code + word));
        }
        assertEquals(Arrays.asList("5;cl長好", "5c長好", "5;1ocl長輩好", "51c長輩好"), codes);
    }

    @Test public void failedUnitsNeverWriteFragmentsOrSkipNextPhrase() {
        List<String> writes = new ArrayList<>();
        Mapping ni = row("你", "su3"), hao = row("好", "cl3"), missing = row("好天", "clwu0");
        for (List<Mapping> phrase : Arrays.asList(Arrays.asList(ni, missing), Arrays.asList(missing, ni),
                Arrays.asList(row("天", null), hao), Arrays.asList(row("你", null), hao))) {
            PhraseLearning.learn(phrase, true, word -> word.equals("天") ? null :
                    Collections.singletonList(word.equals("你") ? ni : hao),
                    (code, word) -> writes.add(code + word));
        }
        assertEquals(Arrays.asList("sucl你好", "sc你好"), writes);
    }

    @Test public void missingAndEmptyRowsRejectEachPositionAndResume() {
        for (boolean absent : new boolean[]{true, false}) {
            for (boolean multi : new boolean[]{true, false}) {
                for (boolean first : new boolean[]{true, false}) {
                    List<String> writes = new ArrayList<>();
                    Mapping bad = row(multi ? "好天" : "天", "");
                    Mapping ni = row("你", "su3"), hao = row("好", "cl3");
                    List<Mapping> invalid = first ? Arrays.asList(bad, ni) : Arrays.asList(ni, bad);
                    for (List<Mapping> phrase : Arrays.asList(invalid, Arrays.asList(ni, hao))) {
                        PhraseLearning.learn(phrase, true, word -> {
                            if (word.equals("好")) return Collections.singletonList(hao);
                            return absent ? Collections.emptyList() : Collections.singletonList(row("天", ""));
                        }, (code, word) -> writes.add(code + word));
                    }
                    assertEquals(Arrays.asList("sucl你好", "sc你好"), writes);
                }
            }
        }
    }

    @Test public void identicalCodesWriteOnce() {
        List<String> writes = new ArrayList<>();
        PhraseLearning.learn(Arrays.asList(row("一", "u"), row("五", "j3")), true,
                word -> null, (code, word) -> writes.add(code));
        assertEquals(Collections.singletonList("uj"), writes);
    }

    @Test public void validateSecondRecordIndependently() {
        Mapping second = row("好", "cl3");
        second.setRelatedPhraseRecord();
        assertTrue(PhraseLearning.validSecond(second));
        second.setEnglishSuggestionRecord();
        assertFalse(PhraseLearning.validSecond(second));
    }
}

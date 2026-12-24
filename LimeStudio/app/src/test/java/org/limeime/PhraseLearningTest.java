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

    @Test public void commitsOnlyConsumedKeys() {
        assertEquals(3, PhraseLearning.consumed("wu0", "wu0 fu4"));
        assertEquals(6, PhraseLearning.consumed("sucl", "su3cl3wu0"));
        assertEquals(2, PhraseLearning.consumed("sucl", "su"));
        for (String input : Arrays.asList("su3cl3", "suc", "su3", "su", "su3 ", "abc")) {
            int n = PhraseLearning.consumed("su3", input);
            String suffix = PhraseLearning.hasRemainder(input, n) ? input.substring(n) : "";
            assertEquals(input, input.equals("su3cl3") ? "cl3" : input.equals("suc") ? "c" : "", suffix);
        }
    }

    /** Second review H2: a phrase with more characters than were typed takes every typed key. */
    @Test public void longerPhraseTakesEveryTypedKey() {
        for (String[] pick : new String[][]{{"體育會", "wum4cjo4", "wu3m4cj"}, {"怎麼說", "ypa8gji", "yp3a86gj"},
                {"你好", "sucl", "su3c"}, {"你好", "sucl", "su3"}}) {
            String code = PhraseLearning.withoutTones(pick[1]);
            assertEquals(pick[0], pick[2].length(), PhraseLearning.consumed(code, pick[2]));
            assertFalse(PhraseLearning.hasRemainder(pick[2] + " ", PhraseLearning.consumed(code, pick[2] + " ")));
        }
        // The next key does not belong to the phrase.
        assertEquals(4, PhraseLearning.consumed("5j", "56j4w"));
    }

    /** The search uses only the last of several tones. The pick takes the others with it. */
    @Test public void pickTakesReplacedTones() {
        // Code of the row, typed keys, the keys that count, the keys that stay.
        for (String[] pick : new String[][]{{"cl3", "cl63", "cl3", ""}, {"cl3", "cl33", "cl3", ""}, {"cl6", "cl36", "cl6", ""},
                {"cl3", "cl 3", "cl3", ""}, {"su3", "su63cl3", "su3cl3", "cl3"}, {"su3", "su3cl63", "su3cl3", "cl63"},
                {"sucl", "su3cl63wu0", "su3cl3wu0", "wu0"}, {"su3cl3", "su3cl63wu0", "su3cl3wu0", "wu0"},
                {"cl3", "cl636w", "cl6w", "w"}, {"cl3", "cl63 ", "cl3 ", " "},
                // The table has no character with the last tone, so all tones stay.
                {"su3", "su37", "su37", "7"}, {"su3", "su372k", "su372k", "72k"}}) {
            assertEquals(pick[1], pick[3], pick[1].substring(PhraseLearning.consumed(pick[0], pick[1], pick[2])));
        }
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

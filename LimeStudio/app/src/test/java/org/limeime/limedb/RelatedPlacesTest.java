package org.limeime.limedb;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;

import org.junit.Test;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Random;

/** A pair that the user moved keeps its place among the numbers of a new table, and gets no supplied number. */
public class RelatedPlacesTest {

    private static RelatedPlaces.Edit raised(int old) {
        return new RelatedPlaces.Edit(old, Collections.emptyList(), null);
    }

    /** The released number is far from all other numbers in these tests. */
    private static RelatedPlaces.Edit lowered(int old, int newNumber) {
        return new RelatedPlaces.Edit(old, Collections.singletonList(1_000_000), newNumber);
    }

    private static List<Integer> place(List<Integer> old, List<Integer> table, RelatedPlaces.Edit... edits) {
        RelatedPlaces.place(Arrays.asList(edits), old, table, Collections.emptyList());
        List<Integer> result = new ArrayList<>();
        for (RelatedPlaces.Edit edit : edits) result.add(edit.number());
        return result;
    }

    @Test
    public void raisedPairKeepsItsPlaceFromTheTop() {
        List<Integer> table = Arrays.asList(9000, 7000, 5000, 3000);
        int[][] cases = {{50, 9001}, {35, 7001}, {25, 5001}, {15, 3001}};
        for (int[] item : cases) {
            assertEquals(Collections.singletonList(item[1]),
                    place(Arrays.asList(40, 30, 20, item[0]), table, raised(item[0])));
        }
        assertEquals(Collections.singletonList(799), place(Arrays.asList(40, 30, 20, 5), Arrays.asList(900, 800), raised(5)));
    }

    @Test
    public void loweredPairKeepsTheNumberOfPairsBehindIt() {
        List<Integer> table = Arrays.asList(9000, 7000, 5000, 3000, 1000);
        assertEquals(Collections.singletonList(1001), place(Arrays.asList(40, 30, 15, 10), table, lowered(15, 8000)));
        assertEquals(Collections.singletonList(3001), place(Arrays.asList(40, 25, 20, 10), table, lowered(25, 8000)));
        assertEquals(Collections.singletonList(999), place(Arrays.asList(40, 30, 20, 5), table, lowered(5, 8000)));
        // Never above its new number, and not the number itself: LIME would take the pair for a supplied one.
        assertEquals(Collections.singletonList(1999), place(Arrays.asList(40, 25, 20, 10), table, lowered(25, 2000)));
    }

    @Test
    public void firstWordWithoutNewPairsKeepsTheNumbers() {
        List<Integer> none = Collections.emptyList();
        assertEquals(Arrays.asList(9, 500), place(Arrays.asList(9, 500, 30), none, raised(9), raised(500)));
        assertEquals(Collections.singletonList(3), place(Arrays.asList(9, 30), none, lowered(9, 4)));
    }

    @Test
    public void severalEditsKeepTheirOrder() {
        List<Integer> table = Arrays.asList(9000, 7000, 5000);
        assertEquals(Arrays.asList(7001, 9003, 9002),
                place(Arrays.asList(35, 99, 98, 40, 30), table, raised(35), raised(99), raised(98)));
        assertEquals(Arrays.asList(98, 99),
                place(Arrays.asList(20, 60, 70, 10), table, raised(20), lowered(60, 100)));
        assertEquals(Arrays.asList(5002, 5001), place(Arrays.asList(40, 25, 20, 15, 10),
                Arrays.asList(9000, 7000, 5000, 3000), lowered(25, 8000), raised(15)));
        // Equal numbers have no fixed order, so they get different ones.
        assertEquals(Arrays.asList(7003, 7002), place(Arrays.asList(35, 35, 40, 30), table, raised(35), raised(35)));
    }

    /** Small numbers, so that they often meet. */
    @Test
    public void newNumberIsNeverASuppliedOneOrThatOfAnotherPair() {
        Random random = new Random(7);
        for (int round = 0; round < 200_000; round++) {
            // Near 0 there is not always space for the order. Then only the other rules hold.
            boolean space = round % 2 == 0;
            int scale = space ? 20 : 0;
            List<RelatedPlaces.Edit> edits = new ArrayList<>();
            List<Integer> old = new ArrayList<>();
            List<Integer> table = new ArrayList<>();
            List<Integer> others = new ArrayList<>();
            for (int i = random.nextInt(4); i >= 0; i--) {
                List<Integer> released = random.nextInt(3) == 0
                        ? Collections.emptyList() : Collections.singletonList(1 + random.nextInt(12));
                Integer newNumber = random.nextInt(3) == 0 ? null : scale + 1 + random.nextInt(20);
                int number = 1 + random.nextInt(12);
                if (released.contains(number) || newNumber != null && newNumber == number) continue;
                edits.add(new RelatedPlaces.Edit(number, released, newNumber));
                old.add(number);
            }
            for (int i = random.nextInt(6); i > 0; i--) old.add(random.nextInt(12));
            for (int i = random.nextInt(6); i > 0; i--) table.add(scale + 1 + random.nextInt(20));
            for (int i = random.nextInt(3); i > 0; i--) others.add(random.nextInt(6));

            RelatedPlaces.place(edits, old, table, others);

            HashSet<Integer> used = new HashSet<>(table);
            used.addAll(others);
            for (RelatedPlaces.Edit edit : edits) {
                int number = edit.number();
                String message = "round " + round + ": " + describe(edits) + ", old " + old + ", new " + table
                        + ", others " + others + ", failed for " + edit.old;
                assertTrue(message, number >= 0);
                assertTrue(message, !edit.supplied.contains(number));
                assertTrue(message, number == 0 || used.add(number));
                assertTrue(message, !edit.lowered || edit.newNumber == null || number < edit.newNumber);
                for (RelatedPlaces.Edit other : edits) {
                    assertTrue(message + ", other " + other.old + " -> " + other.number(),
                            !space || edit.old <= other.old || number > other.number());
                }
            }
        }
    }

    private static String describe(List<RelatedPlaces.Edit> edits) {
        StringBuilder result = new StringBuilder();
        for (RelatedPlaces.Edit edit : edits) {
            result.append(edit.old).append(" (supplied ").append(edit.supplied).append(", new ")
                    .append(edit.newNumber).append(edit.lowered ? ", lowered" : "").append(") -> ")
                    .append(edit.number()).append("; ");
        }
        return result.toString();
    }
}

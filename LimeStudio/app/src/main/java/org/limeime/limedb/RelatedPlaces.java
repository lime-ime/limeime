package org.limeime.limedb;

import java.util.ArrayList;
import java.util.Collection;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

/**
 * New numbers for the related pairs whose number the user changed.
 *
 * <p>LIME shows the pairs of one first word in the order of their numbers. A new supplied table has another
 * scale, so the old number of such a pair has no meaning in it. The pair keeps its place in the order instead:
 * as many pairs of the new table stay before it, or behind it if the user moved it down, as before.
 *
 * <p>LIME sees that a number is from the user only because no supplied table has it for this pair. So the new
 * number must not be one of the supplied numbers of the pair.
 */
final class RelatedPlaces {

    static final class Edit {
        /** The number of the user. It is above 0. */
        final int old;
        /** The numbers that LIME ever supplied for this pair. */
        final Set<Integer> supplied = new HashSet<>();
        /** The user made the number lower than the supplied one. */
        final boolean lowered;
        /** The number in the new table, or null. A lowered pair stays below it. */
        final Integer newNumber;
        private final int lowest;
        private int number;
        private int limit;

        Edit(int old, Collection<Integer> released, Integer newNumber) {
            this.old = old;
            this.newNumber = newNumber;
            supplied.addAll(released);
            if (newNumber != null) supplied.add(newNumber);
            lowered = !released.isEmpty() && old < Collections.min(released);
            // LIME gives 0 to a pair that it learned, so without a released number 0 is no sign of an edit.
            lowest = released.isEmpty() ? 1 : 0;
        }

        int number() {
            return number;
        }
    }

    private static final int NONE = -1;

    private final List<Edit> edits;
    private final List<Integer> old;
    private final List<Integer> table;
    private final Set<Integer> taken;

    private RelatedPlaces(List<Edit> edits, List<Integer> old, List<Integer> table, Collection<Integer> others) {
        this.edits = new ArrayList<>(edits);
        // From the first place to the last. Equal numbers keep their order.
        Collections.sort(this.edits, (a, b) -> Integer.compare(b.old, a.old));
        this.old = old;
        this.table = new ArrayList<>(table);
        Collections.sort(this.table, Collections.reverseOrder());
        taken = new HashSet<>(table);
        taken.addAll(others);
    }

    /**
     * Gives each edit of one first word its new number.
     *
     * @param old    the numbers of all present pairs with this first word, also of the edits
     * @param table  the numbers of the other pairs in the new table
     * @param others the numbers of the pairs that stay and are not in the new table
     */
    static void place(List<Edit> edits, List<Integer> old, List<Integer> table, Collection<Integer> others) {
        RelatedPlaces places = new RelatedPlaces(edits, old, table, others);
        places.calculate();
        places.setLimits();
        places.choose();
    }

    private void calculate() {
        List<Integer> group = new ArrayList<>(table);
        Edit last = null;
        for (int i = 0; i < edits.size(); i++) {
            Edit edit = edits.get(i);
            int number = table.isEmpty() ? edit.old : numberAt(group, positionOf(edit, group.size()), edits.size() - i);
            if (edit.lowered && edit.newNumber != null) number = Math.min(number, edit.newNumber);
            if (last != null) number = Math.min(number, last.old == edit.old ? last.number : last.number - 1);
            edit.number = Math.max(number, 0);
            group.add(countAbove(group, edit.number), edit.number);
            last = edit;
        }
    }

    /** How many pairs of the new order are before this one. */
    private int positionOf(Edit edit, int size) {
        if (!edit.lowered) return Math.min(countAbove(old, edit.old), size);
        int behind = 0;
        for (int number : old) if (number < edit.old) behind++;
        // The edits with a smaller number are not in the new order yet. They go behind this pair later.
        for (Edit other : edits) if (other.old < edit.old) behind--;
        return Math.max(size - Math.max(behind, 0), 0);
    }

    /** @param space the next edits can go directly behind this one, so it leaves space for them */
    private static int numberAt(List<Integer> group, int position, int space) {
        if (position == 0) return group.get(0) + space;
        if (position == group.size()) return group.get(position - 1) - 1;
        int before = group.get(position - 1);
        int after = group.get(position);
        return after + Math.max(Math.min(space, before - after - 1), 0);
    }

    /** The highest number that each edit can have, so that no lowered pair rises and the order stays. */
    private void setLimits() {
        int above = Integer.MAX_VALUE;
        for (Edit edit : edits) {
            int limit = above;
            if (edit.lowered && edit.newNumber != null) limit = Math.min(limit, edit.newNumber);
            if (limit != Integer.MAX_VALUE) {
                while (limit >= edit.lowest && !isFree(edit, limit)) limit--;
                if (limit < edit.lowest) limit = NONE;
                else above = Math.max(limit - 1, 0);
            }
            edit.limit = limit;
        }
    }

    /** From the last place to the first, so that a pair that moves up pushes the pairs before it. */
    private void choose() {
        int floor = NONE;
        for (int i = edits.size() - 1; i >= 0; i--) {
            Edit edit = edits.get(i);
            int number = edit.limit == NONE ? NONE : nearest(edit, floor, edit.limit);
            // Near 0 there can be too little space. Then a lowered pair stays low, and the order gives way.
            if (number == NONE && edit.lowered && edit.limit != NONE) number = nearest(edit, NONE, edit.limit);
            if (number == NONE) number = nearest(edit, floor, Integer.MAX_VALUE);
            edit.number = number;
            taken.add(number);
            floor = Math.max(floor, number);
        }
    }

    /** The free number that is nearest to the calculated one, if possible between the same two pairs. */
    private int nearest(Edit edit, int floor, int limit) {
        int before = Integer.MAX_VALUE;
        int after = NONE;
        for (int number : table) {
            if (number > edit.number) before = Math.min(before, number);
            else after = Math.max(after, number);
        }
        int lowest = Math.max(floor + 1, edit.lowest);
        // 0 is the last place, and there can be several pairs with it.
        if (limit == 0) return edit.lowest == 0 ? 0 : NONE;
        if (edit.number == 0 && edit.lowest == 0) return 0;
        int start = Math.min(Math.max(edit.number, lowest), limit);
        if (start < lowest) return NONE;
        if (isFree(edit, start)) return start;

        int number = edit.lowered
                ? down(edit, start, Math.max(lowest, after + 1)) : up(edit, start, Math.min(limit, before - 1));
        if (number == NONE) {
            number = edit.lowered
                    ? up(edit, start, Math.min(limit, before - 1)) : down(edit, start, Math.max(lowest, after + 1));
        }
        if (number != NONE) return number;

        int higher = up(edit, start, limit);
        int lower = down(edit, start, lowest);
        if (higher == NONE || lower == NONE) return Math.max(higher, lower);
        if (higher - start == start - lower) return edit.lowered ? lower : higher;
        return higher - start < start - lower ? higher : lower;
    }

    private int up(Edit edit, int start, int end) {
        for (int number = start; number < end; ) if (isFree(edit, ++number)) return number;
        return NONE;
    }

    private int down(Edit edit, int start, int end) {
        for (int number = start; number > end; ) if (isFree(edit, --number)) return number;
        return NONE;
    }

    private boolean isFree(Edit edit, int number) {
        return !edit.supplied.contains(number) && (number == 0 || !taken.contains(number));
    }

    private static int countAbove(List<Integer> numbers, int number) {
        int count = 0;
        for (int other : numbers) if (other > number) count++;
        return count;
    }
}

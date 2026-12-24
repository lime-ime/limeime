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

import Foundation

/// New numbers for the related pairs whose number the user changed. The same rules as in Android `RelatedPlaces`,
/// which explains them.
///
/// LIME shows the pairs of one first word in the order of their numbers. A new supplied table has another scale, so
/// such a pair keeps its place in the order and gets a new number for it. The number must not be one that LIME
/// supplied for the pair, because otherwise it no longer shows that the user changed it.
struct RelatedPlaces {

    final class Edit {
        /// The number of the user. It is above 0.
        let old: Int
        /// The numbers that LIME ever supplied for this pair
        let supplied: Set<Int>
        /// The user made the number lower than the supplied one.
        let lowered: Bool
        /// The number in the new table. A lowered pair stays below it.
        let newNumber: Int?
        fileprivate let lowest: Int
        fileprivate(set) var number = 0
        fileprivate var limit = 0

        /// - Parameters:
        ///   - released: the numbers that LIME supplied for the pair before
        ///   - new: its numbers in the new table
        init(old: Int, released: [Int], new: [Int]) {
            self.old = old
            newNumber = new.min()
            supplied = Set(released).union(new)
            lowered = released.min().map { old < $0 } ?? false
            // LIME gives 0 to a pair that it learned, so without a released number 0 is no sign of an edit.
            lowest = released.isEmpty ? 1 : 0
        }
    }

    private static let none = -1

    private let edits: [Edit]
    private let old: [Int]
    private let table: [Int]
    private var taken: Set<Int>

    /// Gives each edit of one first word its new number.
    /// - Parameters:
    ///   - old: the numbers of all present pairs with this first word, also of the edits
    ///   - table: the numbers of the other pairs in the new table
    ///   - others: the numbers of the pairs that stay and are not in the new table
    static func place(_ edits: [Edit], old: [Int], table: [Int], others: [Int]) {
        var places = RelatedPlaces(edits, old: old, table: table, others: others)
        places.calculate()
        places.setLimits()
        places.choose()
    }

    private init(_ edits: [Edit], old: [Int], table: [Int], others: [Int]) {
        // From the first place to the last. Equal numbers keep their order: the sort of Swift does not promise that.
        self.edits = edits.enumerated()
            .sorted { $0.element.old != $1.element.old ? $0.element.old > $1.element.old : $0.offset < $1.offset }
            .map(\.element)
        self.old = old
        self.table = table.sorted(by: >)
        taken = Set(table).union(others)
    }

    private func calculate() {
        var group = table
        var last: Edit?
        for (index, edit) in edits.enumerated() {
            var number = table.isEmpty ? edit.old
                : Self.number(in: group, at: position(of: edit, size: group.count), space: edits.count - index)
            if edit.lowered, let new = edit.newNumber { number = min(number, new) }
            if let last { number = min(number, last.old == edit.old ? last.number : last.number - 1) }
            edit.number = max(number, 0)
            group.insert(edit.number, at: Self.count(in: group, above: edit.number))
            last = edit
        }
    }

    /// How many pairs of the new order are before this one
    private func position(of edit: Edit, size: Int) -> Int {
        guard edit.lowered else { return min(Self.count(in: old, above: edit.old), size) }
        // The edits with a smaller number are not in the new order yet. They go behind this pair later.
        let behind = old.filter { $0 < edit.old }.count - edits.filter { $0.old < edit.old }.count
        return max(size - max(behind, 0), 0)
    }

    /// - Parameter space: the next edits can go directly behind this one, so it leaves space for them
    private static func number(in group: [Int], at position: Int, space: Int) -> Int {
        if position == 0 { return group[0] + space }
        if position == group.count { return group[position - 1] - 1 }
        return group[position] + max(min(space, group[position - 1] - group[position] - 1), 0)
    }

    /// The highest number that each edit can have, so that no lowered pair rises and the order stays
    private func setLimits() {
        var above = Int.max
        for edit in edits {
            var limit = above
            if edit.lowered, let new = edit.newNumber { limit = min(limit, new) }
            if limit != Int.max {
                while limit >= edit.lowest, !isFree(edit, limit) { limit -= 1 }
                if limit < edit.lowest { limit = Self.none } else { above = max(limit - 1, 0) }
            }
            edit.limit = limit
        }
    }

    /// From the last place to the first, so that a pair that moves up pushes the pairs before it
    private mutating func choose() {
        var floor = Self.none
        for edit in edits.reversed() {
            var number = edit.limit == Self.none ? Self.none : nearest(edit, floor: floor, limit: edit.limit)
            // Near 0 there can be too little space. Then a lowered pair stays low, and the order gives way.
            if number == Self.none, edit.lowered, edit.limit != Self.none {
                number = nearest(edit, floor: Self.none, limit: edit.limit)
            }
            if number == Self.none { number = nearest(edit, floor: floor, limit: Int.max) }
            edit.number = number
            taken.insert(number)
            floor = max(floor, number)
        }
    }

    /// The free number that is nearest to the calculated one, if possible between the same two pairs
    private func nearest(_ edit: Edit, floor: Int, limit: Int) -> Int {
        let before = table.filter { $0 > edit.number }.min() ?? Int.max
        let after = table.filter { $0 <= edit.number }.max() ?? Self.none
        let lowest = max(floor + 1, edit.lowest)
        // 0 is the last place, and there can be several pairs with it.
        if limit == 0 { return edit.lowest == 0 ? 0 : Self.none }
        if edit.number == 0, edit.lowest == 0 { return 0 }
        let start = min(max(edit.number, lowest), limit)
        if start < lowest { return Self.none }
        if isFree(edit, start) { return start }

        let near = { (up: Bool) in
            up ? self.up(edit, start, min(limit, before - 1)) : self.down(edit, start, max(lowest, after + 1))
        }
        var number = near(!edit.lowered)
        if number == Self.none { number = near(edit.lowered) }
        if number != Self.none { return number }

        let higher = up(edit, start, limit), lower = down(edit, start, lowest)
        if higher == Self.none || lower == Self.none { return max(higher, lower) }
        if higher - start == start - lower { return edit.lowered ? lower : higher }
        return higher - start < start - lower ? higher : lower
    }

    private func up(_ edit: Edit, _ start: Int, _ end: Int) -> Int {
        var number = start
        while number < end {
            number += 1
            if isFree(edit, number) { return number }
        }
        return Self.none
    }

    private func down(_ edit: Edit, _ start: Int, _ end: Int) -> Int {
        var number = start
        while number > end {
            number -= 1
            if isFree(edit, number) { return number }
        }
        return Self.none
    }

    private func isFree(_ edit: Edit, _ number: Int) -> Bool {
        !edit.supplied.contains(number) && (number == 0 || !taken.contains(number))
    }

    private static func count(in numbers: [Int], above number: Int) -> Int {
        numbers.filter { $0 > number }.count
    }
}

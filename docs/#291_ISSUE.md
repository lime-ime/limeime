# Issue #291: A candidate list appears after the input has ended

Issue: https://github.com/lime-ime/limeime/issues/291

## Current status

The repair was merged with pull request #276. It is not in a release yet.

## Problem statement

If the input ends while a search is running, its list appears later, with no keys in the input. Space or Enter then inserts its first word.

## Reproduction and evidence

- The test makes the search slow (0.3 seconds), types one key and presses Backspace at once. A second case ends the input with a key that is no root.
- Without the repair the old list appears and a candidate is selected. With it nothing appears.
- With a normal table a search takes much less time, so a user sees this only on a slow or busy phone. We found it by reading the code, and have no report of it from a user.

## Affected platforms

iOS, LIME 6.1.38 (read in its code). Android was not checked for this case; a related Android fault is #253.

## Root cause

`clearComposing`, `cancelComposing` and `finishComposing` in `KeyboardViewController.swift` emptied the input but did not change `currentSearchID`. A search compares this number at its end. It was still equal, so the result was accepted.

## Fix

The three functions take a new search number (09e8aa95).

One thing changes with it: after a key that is no root, such as `?`, the related words of the word before no longer appear. They would not fit after that key.

## Why no regression test found it

At 6.1.38 no app test ran on GitHub for pull requests. In detail:

- **There was no test** that ended an input during a search.
- **The fault needs time.** The replacement database of the unit tests answers at once, so a search never runs when the input ends. The iOS tests of the candidate flow set the list by hand.

## Regression tests now

iOS `KeyboardViewControllerTest/testSlowSearchShowsNothingAfterTheInputEnds`, with a search that is slow on purpose. It failed without the repair and passes with it. It did not run on 6.1.38.

They run in the LDQP gate on GitHub for pull requests. The iOS half has not finished on GitHub yet.

## Verification done and still open

Confirmed:

- With a slow search the late list appears without the repair and not with it: test on iOS 27.2 and iOS 18.1 simulators.

Still needs a test:

- The fault on a build of 6.1.38. The cause is read in its code.
- Whether it happens with a normal table and a normal search time.
- The iOS half of the gate on GitHub.
- A real phone.

## Known limits

The related words after a key that is no root do not appear on iOS. On Android they still can.

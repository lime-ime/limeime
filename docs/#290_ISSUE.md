# Issue #290: Enter inserts a wrong candidate after a pick from the scrolled strip

Issue: https://github.com/lime-ime/limeime/issues/290

## Current status

The repair was merged with pull request #276. It is not in a release yet.

## Problem statement

After a pick from the scrolled candidate strip, Android marks a candidate in the middle of the next list. Enter inserts that one, although the user never touched it.

## Reproduction and evidence

- 注音連打, `56j4`, swipe once, tap 侏 (number 11 of 131), then Enter.
- Captured on the released code (`1ec43469`) three times of three: the selected position was 7, not the first candidate, and Enter inserted 呜, 误 or 誤, depending on the order at that moment.
- The space key did not insert that wrong word in the same captures.

## Affected platforms

Android only, LIME 6.1.38. The candidate bar of iOS does not calculate the choice from a touch position.

## Root cause

`CandidateView.java` calculates the marked candidate while it draws: `touchX + scrollX` inside the width of a word. Without a touch, `touchX` is -1 (`OUT_OF_BOUNDS`). With a scrolled strip the sum is still inside a word, so a word is marked. The new list was drawn once with the old scroll position.

## Fix

The calculation runs only if there is a touch (2ab102b9). Tapping, scrolling and the first mark of a new list are unchanged.

## Why no regression test found it

At 6.1.38 no app test ran on GitHub for pull requests. In detail:

- **There was no test.** `CandidateViewTest` had 15 tests, of the toast, of dictation, of the position of the popup and of lists without a mark. None scrolled the strip and none pressed Enter after a pick.
- **It needs the way of the user**: a real strip that is drawn, a swipe, a pick and a key. A test of the class with a list alone does not draw with a scroll position.

## Regression tests now

Android keyboard test `LDQPHostTest/enterTakesFirstCandidateAfterScrolledPick`. It failed on the state of the branch before the repair and passes now. On 6.1.38 the fault was captured, but this test did not run there.

They run in the LDQP gate on GitHub for pull requests. The Android half passed on GitHub.

## Verification done and still open

Confirmed:

- The fault: captured on the released code, 3 of 3.
- The repair: the test passes on an Android 15 emulator and on GitHub.

Still needs a test:

- A physical keyboard.
- A real phone.

## Known limits

A physical keyboard was not tested.

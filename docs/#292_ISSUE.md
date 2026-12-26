# Issue #292: Typed keys stay in the text after a digit or symbol

Issue: https://github.com/lime-ime/limeime/issues/292

## Current status

The repair was merged with pull request #276. It is not in a release yet.

## Problem statement

A key that is no root (a digit or a symbol) inserts the marked candidate and then itself. If the candidate uses only a part of the typed keys, iOS leaves the rest as text.

## Reproduction and evidence

- 倉頡, 智慧組詞 off, `abmz`, pick 明 (`ab`), 一 (`m`) is marked, press `1`. Expected: 明一1. Without the repair: 明一z1. These steps follow from the code and the 倉頡 table (`mz` is no code). They were not run in the app.
- The test does the same with the real keyboard class and a small table: `abcd`, 明, 金, `1` gave 明金d1 without the repair and gives 明金1 now.
- 6.1.38 has the same code (read); the test did not run on 6.1.38.

## Affected platforms

iOS, LIME 6.1.38. Android removes the rest (`commitText` replaces the composing text).

## Root cause

The last branch of the character handling in `KeyboardViewController.swift` called `pickHighlightedCandidate()` and inserted the character. iOS keeps the typed keys as normal text in the field. Nobody deleted those that the pick had left.

## Fix

After a pick the remaining keys are deleted before the character is inserted (770dd031). If no candidate is marked, the typed keys stay as before.

## Why no regression test found it

At 6.1.38 no app test ran on GitHub for pull requests. In detail:

- **There was no test** for a digit or symbol while keys were left after a pick.
- **It was tested only in part.** iOS tests of the end key (for example `testEndkeyCommitCandidateResolutionIsSeparateFromDefaultHighlighting`) checked which candidate is taken, not what the text field contains afterwards.
- No test compared the text of Android and iOS for the same keys.

## Regression tests now

iOS `KeyboardViewControllerTest/testKeyThatIsNoRootEndsPhrase` reads the text field for three cases. It failed on earlier states of the branch and passes now.

They run in the LDQP gate on GitHub for pull requests. The iOS half has not finished on GitHub yet.

## Verification done and still open

Confirmed:

- The keys stay without the repair and go with it: test with the keyboard class and a small table on iOS 27.2 and iOS 18.1 simulators.

Still needs a test:

- The steps in the app, also on 6.1.38. The cause is read in its code.
- The iOS half of the gate on GitHub.
- A real phone.

## Known limits

There is no test of these steps in another app.

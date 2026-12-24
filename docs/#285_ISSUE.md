# Issue #285: The bottom row of 倚天 41 moves when Shift is pressed

Issue: https://github.com/lime-ime/limeime/issues/285

## Current status

The repair comes in the same pull request as this report. It is not in a release yet.

## Problem statement

The bottom row of the 倚天 41 keyboard has other key widths with Shift. The keys move under the finger, so a second tap on Shift hits the key beside it.

Related: [#269](https://github.com/lime-ime/limeime/issues/269) asks for another optional layout. This report is only about the keys of the present layout that move with Shift.

## Reproduction and evidence

- Widths of the bottom row in percent. Normal: 15, 15, 10, 20, 10, 15, 15. With Shift: 10, 10, 10, 40, 10, 10, 10.
- Android emulator: a second tap on the place of Shift opened English in 4 of 4 tries. With the repair Shift reacted in 3 of 3.
- iPhone simulator: pictures show that the keys move before the repair and stay after it.

## Affected platforms

Android and iPhone, since 6.1.27, also in 6.1.38. The iPad layouts are not affected.

## Root cause

Commit 732f8180 (1 July 2026) gave the normal bottom row wider side keys and a narrower space key. The page with Shift is another file on both platforms and kept the old widths.

## Fix

The page with Shift has the same widths (c1fce7bd, one layout file for each platform). The order and the functions of the keys are unchanged. A comparison of all layouts showed that only 倚天 41 was different.

## Why no regression test found it

At 6.1.38 no app test ran on GitHub for pull requests. In detail:

- **Tests of the layouts existed, but they tested only a part.** `testShiftedSymbolKeysDoNotShowChineseRootSubLabels` looks at the labels with Shift. `testIPadBottomRowSumsToHundredPercent` adds the widths of the iPad layouts. Both widths above add up to 100, so even the same sum check for the iPhone would not have found it.
- **No test compared a layout with its page with Shift**, on either platform.

## Regression tests now

Android `ShiftedLayoutWidthsTest/shiftedLayoutsKeepTheKeyWidths` and iOS `KeyboardViewControllerTest/testShiftedLayoutsKeepTheKeyWidths` compare every layout with its page with Shift. Both passed with the repair. They did not run on the old code; that they fail there for 倚天 41 is read.

They are in the list of the LDQP gate, which runs on GitHub for pull requests.

## Verification done and still open

Confirmed:

- Android emulator: the second tap opened English in 4 of 4 tries, and none of 3 with the repair.
- iPhone simulator: pictures show that the keys move, and that they stay with the repair.

Still needs a test:

- The new tests on the old code.
- A real phone.

## Known limits

The page with Shift of the stroke keyboard is another keyboard on purpose. The tests leave it out.

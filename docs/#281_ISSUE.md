# Issue #281: iOS 27: the candidates are blurred (iOS 26 probably too)

Issue: https://github.com/lime-ime/limeime/issues/281

## Current status

The repair was merged with pull request #276. It is not in a release yet.

## Problem statement

iOS 27 draws the candidates of LIME blurred. The keys and the rest of the keyboard are sharp.

## Reproduction and evidence

- Open LIME on an iOS 27.2 simulator and type any code. The candidates are blurred in light and dark mode.
- The same build is sharp on iOS 18.1.
- Pictures before and after the repair exist.

## Affected platforms

- iOS 27: confirmed on 27.2 with LIME 6.1.38.
- iOS 26: probable, not tested. The effect of the system begins with that version.
- iOS 18.1: not affected. Android: not affected.

## Root cause

iOS 26 introduced an effect at the edges of each `UIScrollView`. The candidate bar is a scroll view of only one row, so the effects of the upper and the lower edge cover the text. The code of 6.1.38 does not know this effect. It became visible with the newer system, not with a change in LIME.

## Fix

`CandidateScrollView` hides the four edge effects on iOS 26 and later (8fefac5d). The background of the bar and the scrolling are unchanged.

## Why no regression test found it

At 6.1.38 no app test ran on GitHub for pull requests. In detail:

- **It needs a new iOS version.** The code was right on the systems that existed when it was written. On an older simulator no test can find it.
- **There was no test** of the scroll view of the candidate bar.
- **The tests that make pictures check nothing.** `testIOSKeyboardThemeScreenshotLight`, `...Dark` and the others save pictures of the keyboard. Nobody has to look at them, and they do not fail.

## Regression tests now

iOS `KeyboardViewControllerTest/testCandidateScrollViewKeepsGlyphsClearOfSystemEdgeEffects` checks that the four effects are hidden. It failed without the repair on iOS 27.2 and passes with it. Before iOS 26 it checks nothing. It looks at the setting, not at the pixels.

They run in the LDQP gate on GitHub for pull requests. The iOS half has not finished on GitHub yet. The job uses iOS 27.2, so the test can fail there.

## Verification done and still open

Confirmed:

- iOS 27.2 simulator: the candidates are blurred in light and dark mode, and sharp with the repair.
- iOS 18.1 simulator: they are sharp, also without the repair.

Still needs a test:

- iOS 26. The effect of the system begins with that version, so the fault is probable there, but nobody has seen it.
- The iOS half of the gate on GitHub.
- A real phone.

## Known limits

A new effect of a later iOS version would again need a look at pictures.

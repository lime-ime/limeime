# Issue #283: White text on the coloured mark is hard to read in dark mode

Issue: https://github.com/lime-ime/limeime/issues/283

## Current status

The repair comes in the same pull request as this report. It is not in a release yet.

## Problem statement

In dark mode with a coloured theme, the chosen candidate has white text on a light colour. It is the candidate that the user needs most, and it is the hardest to read.

## Reproduction and evidence

- Dark mode, any coloured theme, type a code.
- Contrast of white text on the marks: 1.8 to 2.9. Normal text needs 4.5, large text 3.0. Black text has 7 or more.
- Pictures before and after exist.

## Affected platforms

iPhone in dark mode with a coloured theme, LIME 6.1.38. Android already uses dark text on the mark. The invisible mark of the themes Light and Dark is [#282](./%23282_ISSUE.md), with another cause.

## Root cause

`CandidateBarView.swift` takes one text colour for the complete bar. Since the text follows dark mode (52a0023d, May 2026) that colour is white, also on the light mark.

## Fix

The text on the mark is black in the coloured themes (1fb1e17d). The themes Light and Dark keep white text on their gray mark, contrast 3.3, because candidates are large text (f4e7c157). The colours of the marks are unchanged.

## Why no regression test found it

At 6.1.38 no app test ran on GitHub for pull requests. In detail:

- **There was no test of the contrast.** `testCandidateBarReusesButtonsAndRefreshesTitlesAndHighlight` checks titles and that a mark exists.
- **The tests that make pictures check nothing.** There are tests for the coloured themes, such as `testIOSKeyboardThemeScreenshotPink`, but they only save pictures. The names show dark pictures only for the themes Dark and System, not for the coloured ones.

## Regression tests now

iOS `KeyboardViewControllerTest/testTextOnSelectedCandidatePillIsReadableInEveryTheme` calculates the contrast for each theme in light and dark mode. It passed with the repair. It did not run on the old code; that it fails there is read, and the pictures show the fault.

They are in the list of the LDQP gate, which runs on GitHub for pull requests.

## Verification done and still open

Confirmed:

- The low contrast: pictures of an iOS simulator and the calculated values.
- The repair: the test passes and pictures show it.

Still needs a test:

- The new test on the old code.
- A real phone.

## Known limits

White on gray in the themes Light and Dark is below 4.5 on purpose.

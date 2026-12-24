# Issue #282: The mark of the chosen candidate is almost invisible in dark mode

Issue: https://github.com/lime-ime/limeime/issues/282

## Current status

The repair comes in the same pull request as this report. It is not in a release yet.

## Problem statement

In dark mode the user cannot see which candidate the space key will take. The colour of the mark is almost equal to the colour of the bar.

## Reproduction and evidence

- Dark mode, themes Light, Dark or System, type any code.
- Measured on pictures over a white page: the mark is #3B3B3B, the bar is about #383838 on iOS 27.2. On iOS 18.1 the bar is #696969.
- Pictures before and after exist for iOS 27.2 and 18.1.

## Affected platforms

iPhone in dark mode, LIME 6.1.38. Android and the coloured themes have other colours.

## Root cause

`CandidateBarView.swift` has a fixed colour for the mark in dark mode, `UIColor(white: 0.23, ...)`, since e9886db1 (May 2026, 6.1.12). The background of the bar is not a fixed colour. The system draws it, and it depends on the iOS version and on the page behind it.

## Fix

The mark has the system gray (#8E8E93) in dark mode (fb1a7ae6, 045733c2). A first choice was visible only on iOS 27.2, so it was changed. Light mode is unchanged.

## Why no regression test found it

At 6.1.38 no app test ran on GitHub for pull requests. In detail:

- **A test existed, but it tested only a part.** `testCandidateBarReusesButtonsAndRefreshesTitlesAndHighlight` checks that the mark has a colour. It does not compare the colour with the background.
- **The tests that make pictures check nothing.** `testIOSKeyboardThemeScreenshotDark` and `...SystemDark` save pictures and never fail.
- **It depends on the iOS version**, because the system draws the background.

## Regression tests now

iOS `KeyboardViewControllerTest/testSelectedCandidatePillIsVisibleOnDarkBackdropInEveryTheme` compares the mark with both backgrounds. It failed with the old colour in a run and passes now. `testSelectedCandidatePillStaysWhiteInLightMode` protects light mode.

They are in the list of the LDQP gate, which runs on GitHub for pull requests.

## Verification done and still open

Confirmed:

- The fault and the repair on iOS 27.2 and iOS 18.1 simulators, with a test and pictures.

Still needs a test:

- iOS 26.
- Other pages behind the keyboard. The system mixes their colour into the bar.
- A real phone.

## Known limits

The two backgrounds in the test are measured values. Another page behind the keyboard or a later iOS version can give another colour.

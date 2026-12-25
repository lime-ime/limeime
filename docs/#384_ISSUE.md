# Issue #384: The last row of the full candidate list is behind the navigation bar (Android 15)

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/384
- State: **confirmed defect; repaired in pull request #386, which is merged; not in a release yet**
- Repair: commit `2498883e`
- Classification: display and use. The last row of candidates is hard to read and to tap. No data is changed or lost.
- Affected release: LIME 6.1.38. It is not a regression after 6.1.38.
- Platforms: Android 15 and later. Before Android 15 the window of the keyboard ends above the navigation bar. That follows from the code; it was not run on an older Android. iOS was not examined.
- Related: #382, which sets the height that this repair uses; #385, the width of the same list
- Last reconciled: 2026-12-25

## Problem statement

The arrow at the right of the candidates opens the list of all candidates. After scrolling to the end, the last row still lies behind Back, Home and Recents, and it cannot be scrolled higher. A tap there can hit one of these buttons. The list of related words has the same fault. No user has reported it; it was seen in the check of the release build for LIME 6.

## Root cause

From Android 15 the window of the keyboard reaches under the navigation bar. The container of the candidates and the keys keeps the height of the bar free as bottom padding. The list is a popup of its own from the candidate bar down to the lower edge of the display (`CandidateView.doUpdateCandidatePopup`). It covers the place of the bar too, but nothing kept that height free at the end of the list.

It does not come from R8: the debug build and the release build show the same picture.

## Fix

- The scroll view of the list gets a bottom padding of the same number that the container keeps free. It is read from the container, so there is only one rule for the height.
- `clipToPadding` is off. While the list is scrolled, rows still pass behind the bar.
- With a real keyboard the list opens upwards and the padding is 0. Before Android 15 the container has no such padding, so the number is 0 too.

## Checked by hand

Emulator with Android 15, 1080 x 2220, debug builds of the code before and after the repair.

| Case | Before | After |
|---|---|---|
| Portrait, three buttons, `su3` | last row behind the buttons | last row above them |
| Portrait, gestures, `su3` | last row at the gesture line | last row above it |
| Portrait, related words after 你, both ways | last row behind the bar | last row above it |
| Landscape, gestures, related words | last row at the gesture line | last row above it |
| Landscape, three buttons | the bar is at the side; the last row is free | the same |
| One hand, left and right, both ways of navigation | not compared | last row above the bar |
| List shorter than its place (`zzq`) | not compared | does not scroll |
| Press on the last candidate of the list, portrait, both ways | – | types it |
| The same in landscape | – | types it, both ways |

The released 6.1.38 was looked at once, with `u` in portrait and three buttons: the last row is behind the buttons.

## Regression tests now

`FullListLastRowTest`, from Android 15. It shows the keyboard view in a window and reads the place on the display.

| Test | Code before the repair | With the repair |
|---|---|---|
| `lastRowStopsAboveTheNavigationBar`, three buttons | red: the last row ends at 2220 instead of 2094 | green |
| the same test, gestures | red: 2220 instead of 2157 | green |
| `shortListDoesNotScroll` | green | green |

`shortListDoesNotScroll` is a guard; it does not show the fault.

With the repair, `LIMEServiceTest` (298), and `KeyboardFirstHeightTest`, `CandidateViewTest` and `CandidatePopupAnchorTest` (36 together) pass on the emulator with Android 15.

## Why no regression test found it

The tests of the list compared computed heights. No test looked at where the last row stands on the display after scrolling to the end.

## Still open

- [ ] A test on a real phone with Android 15 or 16.
- [x] The gate on GitHub.
- [x] Merge.
- [ ] Release.

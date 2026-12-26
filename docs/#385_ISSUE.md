# Issue #385: The full candidate list is wider than the keyboard in landscape with three buttons (Android 15)

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/385
- State: **confirmed defect; repaired in pull request #386, which is merged; not in a release yet**
- Repair: commit `88aee95b`
- Classification: display and use. The arrow that closes the list and the last words of the rows are not visible. No data is changed or lost.
- Affected release: LIME 6.1.38. It is not a regression after 6.1.38.
- Platforms: seen on Android 15. Older versions of Android were not run. iOS was not examined.
- Related: #384, the last row of the same list
- Last reconciled: 2026-12-25

## Problem statement

In landscape with three buttons, Back, Home and Recents stand at the left or the right side of the display. The list of all candidates is then wider than the keyboard. The arrow that closes the list and the last words of the rows are behind the buttons or outside the display. No user has reported it; it was seen in the check of the release build for LIME 6.

## Root cause

Android puts the window of the keyboard beside the buttons and beside a display cutout, so the keyboard is narrower than the display. The candidate bar and the keys follow that window. The list is a popup of its own, and `CandidateView.doUpdateCandidatePopup` gave it the width of the whole display. The list starts at the left edge of the keyboard, so it is always too long at the right:

- buttons at the right: the end of the list is behind them;
- buttons at the left: the end of the list is outside the display.

The rows were broken by the same wrong width.

## Fix

- The list takes its width from the container of the candidates and the keys. The same container gives the free height for #384, so there is one rule for both.
- The rows are broken by this width. Nothing is only cut or covered.
- The place that the one-hand mode and the number keyboard leave free at a side is subtracted from this width, as before.

## Checked by hand

Emulator with Android 15, 2220 x 1080 in landscape, three buttons, `su3` and the related words after 你. Debug builds of the code before and after the repair. The four landscape cases were then repeated with a release build that has the repair, with the same result.

| Case | Window of the keyboard | Before | After |
|---|---|---|---|
| Rotation 90 | 0–2094 | arrow behind Home, words behind the buttons | arrow and rows are inside |
| Rotation 270 | 126–2220 | arrow not visible, rows cut at the edge of the display | inside |
| Rotation 90, with a cutout | 126–2094 | arrow not visible, words behind the buttons | inside |
| Rotation 270, with a cutout | 126–2094 | arrow not visible, rows cut at the edge of the display | inside |

With the repair, a press on the arrow closes the list in all four cases.

The candidate bar and the keys are inside the window of the keyboard in all four cases, before and after. They need no repair.

The modes that move the keys to one side, with the repair, on an upright display:

| Case | Result |
|---|---|
| One hand, left and right, three buttons | the list stays on the side of the keys; the last row can be scrolled above the buttons; the arrow closes the list |
| One hand, left and right, gestures | the same, with the gesture line at the bottom |
| Keyboard with numbers only at the left, the right and in the middle, display as wide as a tablet (720 dp), three buttons and gestures | the list stays on the keys; the arrow closes the list. These lists were short, so nothing had to be scrolled |

A number keyboard at one side together with the buttons at the side of the display was not seen: on a display as wide as a tablet, only the upright direction was checked.

The released 6.1.38 was looked at in the same four cases. The arrow that closes the list is not visible in any of them.

## Regression test now

`FullListLastRowTest/listIsNotWiderThanTheKeyboard`, on every version of Android; it was run on Android 15. It shows the keyboard with a free side of 126 pixels and reads the place of the arrow and the end of each row on the display.

| Code | Result |
|---|---|
| before the repair | red: the arrow that closes the list ends at 1080, the keyboard at 954 |
| with the repair, three buttons and gestures | green |

With the repair, the two tests of #384, and `KeyboardFirstHeightTest`, `CandidateViewTest` and `CandidatePopupAnchorTest` (36 together) pass on the emulator with Android 15.

## Why no regression test found it

The tests used a keyboard as wide as the display. No test compared the end of the rows or the arrow with the edge of the keyboard.

## Still open

- [ ] A test on a real phone with three buttons in landscape.
- [x] The gate on GitHub.
- [x] Merge.
- [ ] Release.

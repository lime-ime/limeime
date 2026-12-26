# Issue #382: The keyboard is sometimes drawn too low, under the navigation bar (Android 15)

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/382
- State: **confirmed defect; repaired in pull request #383, which is merged; not in a release yet**
- Repair: commit `ff605c30`
- Classification: display and use. The last row of keys is hard to tap. No data is changed or lost.
- Affected release: LIME 6.1.38. It is not a regression after 6.1.38.
- Platforms: seen on Android 15. Not seen in 85 starts on Android 14. iOS has another keyboard window and was not examined.
- Related: #46, the colour of the strip below the keys
- Last reconciled: 2026-12-25

## Problem statement

After a start of LIME, the whole keyboard sometimes stands too low, mostly by 105 pixels (40 dp, the height of the candidate bar). With three buttons, Back, Home and Recents then lie on Space and Enter. It stays so until the keyboard is closed and opened again. No user has reported it; it was seen while pictures for other issues were made.

## Root cause

- `candidatesView` in `inputcandidate.xml` had `layout_height="0dp"`. Its real height was set later by a message (`resetWidth`). So the first layout after a start of LIME was 105 pixels too short.
- From Android 15, LIME also adds the height of the navigation bar as padding, but only when the window insets arrive. In some starts this too was after the first layout.
- So the window grows just while Android starts to show it. Android 15 then sometimes keeps the old position for the layer that shows the keyboard.

Proof: in all 19 faulty starts of one run (three buttons), the window manager had the window in the right place, 1385 to 2220. SurfaceFlinger drew it somewhere else:

| Top of the drawn layer | Starts | This is the top of the window |
|---|---|---|
| 1490 | 17 | before the candidate bar had its height (105) |
| 1616 | 2 | before the candidate bar and the place of the navigation bar (105 + 126) |

Which step inside Android keeps the old position was not traced. Two earlier explanations, a missing call of the insets listener and a wrong padding in LIME, were tested and are wrong.

## How often

Emulator, 1080 x 2220, a fresh process for each start, the place of the keys read from the screen. Debug builds, if not said otherwise.

| Code | Animations | Navigation | Too low |
|---|---|---|---|
| 6.1.38 | off | three buttons | 7 of 40 |
| 6.1.38, the released build | off | three buttons | 0 of 50 |
| master `fd541289` | off | three buttons | 39 of 220 |
| master `fd541289` | off | gestures | 17 of 110 |
| master `fd541289` | on | three buttons | 0 of 110 |
| repaired | off | three buttons | **0 of 120** |
| repaired | off | gestures | **0 of 140** |
| repaired | on | three buttons | 0 of 40 |
| master, Android 14 | off | both | 0 of 65 |
| master, Android 14 | on | three buttons | 0 of 20 |
| repaired, Android 14 | off | both | 0 of 65 |

- Built in the same way, 6.1.38 and master have the same rate.
- The released build of 6.1.38 is rarer: 0 of 50 here and 0 of 25 before, but it was seen 2 times outside these runs. A release build of master was not measured.
- Test emulators have the animations off. A user has this with 移除動畫 in the accessibility settings. With animations on it was not seen, but 0 of 110 does not exclude a rare case.

## Fix

- `candidatesView` has `wrap_content`, so its first measured height is the right one.
- The container gets the height of the navigation bar when it is made, from the metrics of the display.
- While the bar is visible, a smaller height from Android does not count. In 10 of 240 logged starts Android sent 21 instead of 126 pixels for a moment, because the window was not in its place yet. This number made the window change again.
- The rule is now set where the container is made, so the container after a change of the theme has it too.

With only the first point, 7 of 40 starts with gestures were still 63 pixels too low.

## Consequences

The height of the keyboard window was compared between the old and the new code while LIME kept running: portrait, landscape, gestures, three buttons, dark and light, on a phone (1080 x 2220) and at the size of a tablet (1600 x 2560). It is the same everywhere. One step differs, to the better: right after a change from gestures to three buttons on the phone, the old keyboard was 63 pixels too low until it was opened again.

If Android ever makes the navigation bar lower without a new configuration, the strip below the keys stays as high as before until the view is made again.

## Why no regression test found it

- No test looked at the height of the first layout. The tests looked at the keyboard after it was ready.
- LIME and the window manager both report the right place in a faulty start. Only the pixels on the screen show the fault, and no test compared them.
- The tests of the real keyboard (`LDQPHostTest`) tap the keys where Android reports them and check the text, not the place on the screen.

## Regression tests now

Both are in `KeyboardFirstHeightTest`.

| Test | Code before the repair | With the repair |
|---|---|---|
| `firstLayoutHasTheHeightOfTheCandidateBar` | red: 0 instead of 105 | green |
| `firstLayoutHasThePlaceOfTheNavigationBar`, from Android 15 | red: no place for the bar | green |

They test the condition for the fault, a window that grows after its first layout. They cannot see where Android draws the window.

On the emulator with Android 15, `LIMEServiceTest` (298), `CandidateViewTest` (15), `CandidatePopupAnchorTest` (19), `KeyboardLayoutResourceTest` (11), `LIMEKeyboardSwitcherPolicyTest` (3) and `CandidateMarkTest` (2) pass with the repair.

`LDQPHostTest`, the test with the real keyboard, runs in the gate on GitHub.

## Still open

- [ ] A test on a real phone with Android 15 or 16.
- [x] The gate on GitHub.
- [ ] The complete Android tests on master.
- [x] Merge.
- [ ] Release.
